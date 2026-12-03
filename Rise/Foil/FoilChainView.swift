import SwiftUI
import UIKit
import Vision

/// Inside the alarm: the gap between tonight's finger and tomorrow's, magnified until it fills
/// the phone. The way in is the contact's own crease, which runs off-axis from the contact through
/// both bounding faces. The layers keeping the two surfaces apart are the missions: their lips
/// overlap like shingles, each identified by its numbered edge; the one in use turns toward the
/// reader and shows its setting and its three stops. The tooling plate below holds the nine tools,
/// each seated in a socket cut to its own contour.
struct FoilChainView: View {
    @Bindable var sheet: FoilSheet
    @State private var sampling: MissionKind?
    @State private var dragKind: MissionKind?
    @State private var dragPoint: CGPoint = .zero
    /// Where the finger last settled on a socket: a lift is measured from here.
    @State private var liftFrom: CGPoint?
    @State private var layerDrag: (index: Int, offset: CGSize, axis: Axis?)?
    @State private var editingPhrase: Int?
    @State private var phraseText = ""
    /// The layer turned toward the reader.
    @State private var active = 0
    /// The layer whose opening looks through the camera (Photo) or holds the code (Scan).
    @State private var capturing: Int?
    @State private var scanning: Int?
    @State private var camera = CameraModel()
    @State private var shooting = false
    /// The setup camera runs only while its opening is shown and Rise is in front; a picture taken
    /// in an earlier foreground session is never saved.
    @State private var cameraLife = FoilCaptureLifecycle()
    @State private var cameraGate = FoilForegroundGate()
    /// Advanced by every change of which opening looks out (opened, covered, replaced, dismissed,
    /// another layer turned): a capture stamped with an older generation belongs to an opening that
    /// no longer owns it. A reference, so a capture finishing after the chain is gone still reads it.
    @State private var lease = FoilOpeningLease()
    /// Whether the setup camera's opening is on screen with nothing presented over it, this instant.
    @State private var cameraWatch = FoilCaptureWatch()
    @State private var checkDrag: CGFloat?
    /// The Walk step count when the finger came down on the opening: the stretch is measured from it.
    @State private var walkBase: Int?
    /// Measured width of the return fold's caption (its clearance from the curl is computed from it).
    @State private var captionSize = CGSize(width: 240, height: 32)
    /// The camera carried through the crease: 0 = the crease at the contact, 1 = the whole gap.
    @State private var opened: CGFloat = 0
    /// Text appears only once the opening has made room for it.
    @State private var textIn = false
    @FocusState private var phraseFocused: Bool

    init(sheet: FoilSheet) { self.sheet = sheet }

    /// Already open, the layer `active` turned, `carrying` a tool at a point (layout checks).
    init(openedFor sheet: FoilSheet, active: Int = 0, carrying: (MissionKind, CGPoint)? = nil, capturing: Int? = nil) {
        self.sheet = sheet
        _opened = State(initialValue: 1)
        _textIn = State(initialValue: true)
        _active = State(initialValue: active)
        _capturing = State(initialValue: capturing)
        _dragKind = State(initialValue: carrying?.0)
        _sampling = State(initialValue: carrying?.0)
        _dragPoint = State(initialValue: carrying?.1 ?? .zero)
    }

    private var size: CGSize { sheet.size }
    private var steps: [MissionStep] { sheet.draft?.config.missions ?? [] }
    private var contact: CGPoint { sheet.draft.map { CGPoint(x: $0.anchor.x, y: $0.anchor.y) } ?? CGPoint(x: size.width / 2, y: size.height / 2) }
    /// The waking face's lower surface and the evening face's upper surface: the space between
    /// them is all the room the layers have.
    private var gapTop: CGFloat { sheet.safeTop + 100 }
    private var gapBottom: CGFloat { plateTop - 58 }
    /// Room kept under the last layer for the wake-up check's return fold, so a 30-minute
    /// extension under four layers stays reachable and readable.
    static let foldReserve: CGFloat = FoilReturnFold.reserve
    private var plateTop: CGFloat { size.height - sheet.safeBottom - sheet.reservedBottom - 214 }
    private var top: CGFloat { contact.y + (gapTop - contact.y) * opened }
    private var bottom: CGFloat { contact.y + (restBottom - contact.y) * opened }
    /// Tonight's face at rest: just above the tooling plate. The room the layers do not need is the
    /// last layer's exposed, ruled underside reaching back to tonight, not a blank band.
    private var restBottom: CGFloat { FoilChainLayout.eveningEdge(limit: gapBottom) }

    /// Minutes from tonight (now, as it is set) back to the waking face.
    private var nightMinutes: Int {
        guard let d = sheet.draft else { return 0 }
        return FoilChainLayout.nightMinutes(to: d, now: Date())
    }
    /// The draft's recorded skid in points (the person's own slide on the glass).
    private var skid: CGVector {
        guard let p = sheet.draft?.config.touchPrint else { return .zero }
        return CGVector(dx: p.skid.dx * size.width, dy: p.skid.dy * size.height)
    }
    /// The stop the turned layer shows (the one under the finger while it is dragged sideways).
    private var activeStop: Int {
        guard steps.indices.contains(activeIndex) else { return 1 }
        let step = steps[activeIndex]
        if let d = layerDrag, d.index == activeIndex, d.axis == .horizontal { return FoilStop.index(liveStep(step, dx: d.offset.width).difficulty) }
        return FoilStop.index(step.difficulty)
    }
    private var activeHeight: CGFloat? {
        guard steps.indices.contains(activeIndex) else { return nil }
        return FoilChainLayout.turnedHeight(steps[activeIndex].kind, stop: activeStop)
    }
    /// The layer whose opening is looking out (camera or scanner): it takes the room it needs.
    private var looking: Int? { capturing ?? scanning }
    private var activeIndex: Int { min(max(looking ?? active, 0), max(steps.count - 1, 0)) }

    /// Every layer's frame at rest (fully open), then carried with the opening.
    private var slabs: [FoilChainLayout.Slab] {
        FoilChainLayout.slabs(count: steps.count, active: activeIndex, top: gapTop, bottom: gapBottom - Self.foldReserve,
                              insertion: insertion, looking: looking != nil, activeHeight: activeHeight)
            .map { FoilChainLayout.opened($0, about: contact.y, by: opened) }
    }

    /// A layer's top edge at rest (its own space's origin, in the contact's space).
    private func slabTop(_ i: Int) -> CGFloat {
        let f = slabs
        return f.indices.contains(i) ? f[i].top : contact.y
    }

    private func creaseX(_ y: CGFloat) -> CGFloat {
        FoilChainLayout.creaseX(at: y, contact: contact, width: size.width, skid: skid)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            faces
            underside
            crease
            layers
            insertionPoint
            returnFold
            plate
            creaseToSocket
            if let dragKind {
                // The tool lifted out of the plate keeps its own cut contour.
                FoilTool(kind: dragKind, lifted: true)
                    .frame(width: cellSize.width, height: cellSize.height)
                    .scaleEffect(1.04)
                    .position(dragPoint)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "contact")
        .onAppear {
            if DebugScene.is("foil-sample") { sampling = .shake }
            if DebugScene.is("foil-insert") {
                // Capture: the Walk tool carried up from the plate to the insertion point after layer 1.
                sampling = .walk; dragKind = .walk
                dragPoint = CGPoint(x: size.width * 0.62, y: gapTop + FoilChainLayout.lip * 1.3)
            }
            if DebugScene.is("foil-chain-lift") {
                // Capture: the Photo tool just lifting off the plate, its socket left empty.
                sampling = .photo; dragKind = .photo
                let c = cellCenter(FoilSpec.plate.firstIndex(of: .photo) ?? 6)
                dragPoint = CGPoint(x: c.x + 30, y: c.y - 70)
            }
            if DebugScene.is("foil-chain-carry") {
                // Capture: a fourth tool carried below the last layer while the check is at 30 minutes.
                sampling = .order; dragKind = .order
                dragPoint = CGPoint(x: size.width * 0.38, y: gapBottom - Self.foldReserve - 6)
            }
            if DebugScene.is("foil-chain-turned") { active = min(2, max(steps.count - 1, 0)) }
            if DebugScene.is("foil-chain-photo"), let i = steps.firstIndex(where: { $0.kind == .photo }) { capturing = i }
            // Set was pressed with a reference missing: open straight onto that layer's opening.
            if let i = sheet.needsReference, steps.indices.contains(i) {
                if steps[i].kind == .photo { capturing = i } else { scanning = i }
                active = i
                sheet.needsReference = nil
            }
            if DebugScene.is("foil-chain-open") { opened = 0.35; return }
            withAnimation(.easeInOut(duration: 0.75)) { opened = 1 }
            Task {
                // Words appear only after the faces have parted far enough for them to fit.
                try? await Task.sleep(for: .milliseconds(DebugScene.active ? 0 : 640))
                withAnimation(.easeIn(duration: 0.2)) { textIn = true }
            }
        }
        .onChange(of: capturing) { _, c in
            // A new (or no) opening: not covered until its probe says so.
            runCamera(cameraLife.show(c != nil))
            runCamera(cameraLife.setCovered(false))
        }
        .onChange(of: looking) { _, _ in lease.revoke() }
        .onChange(of: active) { _, _ in lease.revoke() }
        // Dismissed: whatever the camera was taking is no longer this opening's picture.
        .onDisappear { lease.revoke(); runCamera(cameraLife.show(false)) }
        // Locking the phone need not remove this view: the camera stops with the foreground and
        // restarts on return only if a Photo opening is still the one shown.
        .onForeground { active in
            if active { cameraGate.enter() } else { cameraGate.leave(); shooting = false }
            runCamera(cameraLife.setForeground(active))
        }
    }

    // MARK: The two surfaces and the crease

    /// Tomorrow's surface above, tonight's below: the same foil, parted at the contact. Each face
    /// keeps the crease's dip where it crosses it.
    private var faces: some View {
        let time = sheet.draft.map { FoilText.time($0.config.hour, $0.config.minute) } ?? ""
        let dip = 22 - opened * 10
        let topX = creaseX(top), bottomX = creaseX(bottom)
        // The inscriptions sit on the side of each face away from where the crease crosses it.
        let wakingLeft = topX > size.width / 2
        let eveningLeft = bottomX > size.width / 2
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(FoilInk.night)
                .frame(width: size.width, height: max(bottom - top + dip * 2, 0))
                .position(x: size.width / 2, y: (top + bottom) / 2)
            FoilFaceSlab(edge: bottom, creaseX: bottomX, dip: dip, waking: false)
            FoilFaceSlab(edge: top, creaseX: topX, dip: dip, waking: true)
            VStack(alignment: wakingLeft ? .leading : .trailing, spacing: 2) {
                Text("\(time) · you, waking").font(.foil(14, .semibold)).tracking(0.6)
                Text("the first layer under this face runs first").font(.foil(10.5)).opacity(0.75)
            }
            .engraved(FoilInk.boneDim)
            .fixedSize()
            .frame(width: size.width - 48, alignment: wakingLeft ? .leading : .trailing)
            .position(x: size.width / 2, y: top - 50)
            .opacity(textIn ? 1 : 0)
            Text("tonight · \(steps.count) of \(AlarmConfig.maxMissions) layers between them")
                .font(.foil(11)).engraved(FoilInk.boneFaint).fixedSize()
                .frame(width: size.width - 48, alignment: eveningLeft ? .leading : .trailing)
                .position(x: size.width / 2, y: bottom + 26)
                .opacity(textIn ? 1 : 0)
            // The distance between the two faces: the gap the layers keep, measured on the margin,
            // with a tick where each layer's edge meets it.
            FoilGapMeasure(top: top, bottom: bottom, edges: slabs.map(\.bottom), layers: steps.count)
                .opacity(textIn ? 1 : 0)
            // The contact's whorl, passed through on the way in.
            FoilOldPrint(radius: 18, closing: 0)
                .frame(width: 60, height: 60)
                .scaleEffect(1 + opened * 9)
                .opacity(Double(max(0, 1 - opened * 1.4)))
                .position(contact)
                .allowsHitTesting(false)
            Button { sheet.closeChain() } label: {
                Text("Close the contact").font(.foil(13, .semibold)).tracking(0.6).engraved(FoilInk.boneDim).padding(10).foilHitSlop(4)
            }
            .buttonStyle(.plain)
            .position(x: size.width - 90, y: sheet.safeTop + 16)
        }
    }

    /// "Close the contact", where the crease must not cross it either.
    private var closeButton: CGRect { CGRect(x: size.width - 180, y: sheet.safeTop - 6, width: 176, height: 44) }

    /// The faces' inscriptions, where the crease must not cross them.
    private var inscriptionRects: [CGRect] {
        let wakingLeft = creaseX(top) > size.width / 2
        let eveningLeft = creaseX(bottom) > size.width / 2
        let w: CGFloat = 250
        return [CGRect(x: wakingLeft ? 24 : size.width - 24 - w, y: top - 70, width: w, height: 40),
                CGRect(x: eveningLeft ? 24 : size.width - 24 - w, y: bottom + 16, width: w, height: 22)]
    }

    /// The one crease: from the contact, off-axis, through the waking face, every layer and the
    /// evening face. Drawn as a fold: a lit flank and a shadowed flank.
    private var crease: some View {
        // Just into each face (clear of their inscriptions), and broken where the return fold's
        // caption crosses it so no stroke runs through words.
        // Deep into both faces (the waking face up past its inscription's band, tonight's face down
        // through its own), broken only where it would cross words.
        // On through tonight's face to the tooling plate's edge, where it leaves its nick.
        let y0 = top - 84, y1 = plateTop
        let runs = FoilChainLayout.creaseRuns(from: y0, to: y1, avoidingAll: [foldGeometry.caption.insetBy(dx: -8, dy: -6), undersideCaption, closeButton] + inscriptionRects) { creaseX($0) }
        let nx = creaseX(plateTop)
        return ZStack {
            Path { p in
                for r in runs { p.addLines(FoilChainLayout.creasePoints(r) { creaseX($0) }.map { CGPoint(x: $0.x + 1.2, y: $0.y + 1) }) }
            }
            .stroke(Color.black.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Path { p in
                for r in runs { p.addLines(FoilChainLayout.creasePoints(r) { creaseX($0) }) }
            }
            .stroke(FoilInk.bone.opacity(0.55), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
            // The crease's nick in the plate's upper edge.
            Path { p in
                p.move(to: CGPoint(x: nx - 6, y: plateTop))
                p.addLine(to: CGPoint(x: nx, y: plateTop + 4))
                p.addLine(to: CGPoint(x: nx + 6, y: plateTop))
            }
            .stroke(FoilInk.bone.opacity(0.6), lineWidth: 1)
        }
        .opacity(Double(min(opened * 1.6, 1)))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The same crease carried over the layers themselves, so it is never lost behind the turned
    /// face: a fine fold line across every lip and through the turned face. Each layer draws its own
    /// stretch, in its own space, so the crease tilts and lifts with the layer exactly as its notch
    /// does, and a layer lying over another hides the stretch beneath it. It passes the actual
    /// lettering by (measured where drawn, including a sample's Canvas glyphs), and where an
    /// aperture is cut through the layer it meets the near rim, notching it, and resumes from the
    /// far rim.
    private func layerCrease(top t: CGFloat, height h: CGFloat, marks: FoilCreaseMarks.Value) -> some View {
        let x: (CGFloat) -> CGFloat = { creaseX(t + $0) }
        let runs = FoilChainLayout.creaseRuns(from: 0, to: max(h, 0),
                                              outside: marks.keepOut + marks.apertures + [closeButton.offsetBy(dx: 0, dy: -t)], x: x)
        let rims = FoilChainLayout.rimCrossings(from: 0, to: max(h, 0), apertures: marks.apertures, x: x)
        return ZStack {
            Path { p in for r in runs { p.addLines(FoilChainLayout.creasePoints(r, x: x).map { CGPoint(x: $0.x + 1, y: $0.y + 0.8) }) } }
                .stroke(Color.black.opacity(0.55), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            Path { p in for r in runs { p.addLines(FoilChainLayout.creasePoints(r, x: x)) } }
                .stroke(FoilInk.bone.opacity(0.42), style: StrokeStyle(lineWidth: 0.9, lineCap: .round))
            // Where the fold meets an aperture's rim it nicks it: a small V cut into the rim's edge.
            Path { p in for c in rims { p.addLines(FoilChainLayout.rimNotch(c)) } }
                .stroke(Color.black.opacity(0.8), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            Path { p in for c in rims { p.addLines(FoilChainLayout.rimNotch(c)) } }
                .stroke(FoilInk.bone.opacity(0.7), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        }
        // It fades in with its layer (which carries the opening's `opened`).
        .opacity(dragKind == nil ? 1 : 0.5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The turned layer's words (its heading, its sample's caption, its stop labels): the crease
    /// passes them by.
    private var turnedWords: [CGRect] {
        guard slabs.indices.contains(activeIndex) else { return [] }
        let s = slabs[activeIndex]
        return [CGRect(x: 0, y: s.top, width: size.width, height: 30),
                CGRect(x: 0, y: s.bottom - 52, width: size.width, height: 34)]
    }

    /// The crease's last stretch, across the plate into the turned layer's own socket.
    private var creaseToSocket: some View {
        let kind = steps.indices.contains(activeIndex) ? steps[activeIndex].kind : nil
        let socket = kind.flatMap { FoilSpec.plate.firstIndex(of: $0) }.map(cellCenter)
        let nick = CGPoint(x: creaseX(plateTop), y: plateTop + 4)
        let w = (size.width - 40) / 3
        let run = socket.map {
            FoilChainLayout.socketRun(from: nick, to: CGPoint(x: $0.x, y: $0.y - cellSize.height / 2 - 2),
                                      laneTop: plateTop + 34, gutters: [16, 20 + w, 20 + 2 * w, size.width - 16])
        } ?? []
        return ZStack {
            Path { p in p.addLines(run.map { CGPoint(x: $0.x + 1, y: $0.y + 0.8) }) }
                .stroke(Color.black.opacity(0.7), style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
            Path { p in p.addLines(run) }
                .stroke(FoilInk.bone.opacity(0.5), style: StrokeStyle(lineWidth: 0.9, lineCap: .round, lineJoin: .round))
        }
        .opacity(Double(min(opened * 1.6, 1)) * (dragKind == nil ? 1 : 0))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Where the underside's caption sits: on tonight's side of the exposed underside, at the margin.
    private var undersideCaption: CGRect {
        let exit = slabs.last?.bottom ?? top
        let eveningLeft = creaseX(bottom) > size.width / 2
        let w: CGFloat = 170
        return CGRect(x: eveningLeft ? 24 : size.width - 24 - w, y: max(bottom - 34, exit + 4), width: w, height: 18)
    }

    /// The last layer's exposed underside between its edge and tonight's face: the foil's own ten-
    /// minute rules, one for each ten minutes back to tonight, receding toward tonight, each hour's
    /// rule a little stronger. The crease crosses every one of them on its way to the plate.
    private var underside: some View {
        let exit = slabs.last?.bottom ?? top
        let rules = FoilChainLayout.underside(from: exit, to: bottom, minutes: nightMinutes)
        let avoid = [foldGeometry.caption.insetBy(dx: -8, dy: -4), foldGeometry.curl.insetBy(dx: -4, dy: -4), undersideCaption.insetBy(dx: -6, dy: -3)]
        let eveningLeft = creaseX(bottom) > size.width / 2
        return ZStack(alignment: .topLeading) {
            // The underside itself: the last layer's foil seen from below, lit at its edge and
            // receding into the dark toward tonight.
            LinearGradient(colors: [Color(red: 0.17, green: 0.14, blue: 0.22), FoilInk.night.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(width: size.width - 24, height: max(bottom - exit, 0))
                .position(x: size.width / 2, y: (exit + bottom) / 2)
            Canvas { g, _ in
                for r in rules {
                    // Broken around the words and the fold, and dipping where the crease folds it.
                    var spans: [ClosedRange<CGFloat>] = [22...(size.width - 22)]
                    for a in avoid where (a.minY...a.maxY).contains(r.y) {
                        spans = spans.flatMap { s -> [ClosedRange<CGFloat>] in
                            let lo = max(a.minX, s.lowerBound), hi = min(a.maxX, s.upperBound)
                            guard lo < hi else { return [s] }
                            return [s.lowerBound...lo, hi...s.upperBound].filter { $0.upperBound - $0.lowerBound > 2 }
                        }
                    }
                    let cx = creaseX(r.y)
                    for sp in spans {
                        var p = Path()
                        var x = sp.lowerBound
                        p.move(to: CGPoint(x: x, y: r.y + FoilChainLayout.ruleBend(x: x, creaseX: cx)))
                        while x < sp.upperBound {
                            x = min(x + 4, sp.upperBound)
                            p.addLine(to: CGPoint(x: x, y: r.y + FoilChainLayout.ruleBend(x: x, creaseX: cx)))
                        }
                        g.stroke(p, with: .color(FoilInk.bone.opacity(r.hour ? 0.3 : 0.12)), lineWidth: r.hour ? 0.9 : 0.6)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            Text(FoilChainLayout.nightLabel(nightMinutes))
                .font(.foil(10)).engraved(FoilInk.boneFaint).fixedSize()
                .frame(width: undersideCaption.width, alignment: eveningLeft ? .leading : .trailing)
                .position(x: undersideCaption.midX, y: undersideCaption.midY)
                .opacity(textIn && bottom - exit > 60 ? 1 : 0)
        }
        .opacity(Double(opened))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: Layers

    /// Where a carried tool would go, and how far later layers make way for it.
    private var insertion: Int? {
        guard dragKind != nil, dragPoint.y < plateTop - 4, steps.count < AlarmConfig.maxMissions else { return nil }
        let rest = FoilChainLayout.slabs(count: steps.count, active: activeIndex, top: gapTop, bottom: gapBottom - Self.foldReserve,
                                         activeHeight: activeHeight)
        return FoilChainLayout.insertion(at: dragPoint.y, slabs: rest, top: gapTop)
    }

    private func depth(_ i: Int) -> Double {
        let base = Double(FoilStop.index(steps[i].difficulty))
        guard let d = layerDrag, d.index == i, d.axis == .horizontal else { return base }
        return min(max(base + Double(d.offset.width / 70), 0), 2)
    }

    private var layers: some View {
        let frames = slabs
        return ZStack(alignment: .topLeading) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, step in
                if frames.indices.contains(i) {
                    let f = frames[i]
                    let drag = layerDrag?.index == i ? layerDrag!.offset : .zero
                    let depthAxis = layerDrag?.index == i && layerDrag?.axis == .horizontal
                    let isActive = i == activeIndex
                    Group {
                        if isActive {
                            activeLayer(step, index: i, live: depthAxis ? liveStep(step, dx: drag.width) : step,
                                        demonstrating: depthAxis, height: f.height)
                        } else {
                            lip(step, index: i, height: f.height)
                        }
                    }
                    .frame(width: size.width, height: max(f.height, 0))
                    .offset(y: depthAxis ? 0 : drag.height)
                    .position(x: size.width / 2, y: f.top + f.height / 2)
                    // Earlier layers lie over later ones; the turned layer is in front of all.
                    .zIndex(layerDrag?.index == i && !depthAxis ? 20 : (isActive ? 10 : -Double(i)))
                    .opacity(Double(opened))
                    .gesture(layerGesture(i))
                    .animation(.spring(response: 0.35, dampingFraction: 1), value: insertion)
                    .animation(.spring(response: 0.42, dampingFraction: 1), value: activeIndex)
                    // Each stop pushes the turned layer's lower edge deeper, with a click of travel.
                    .animation(.spring(response: 0.28, dampingFraction: 1), value: activeStop)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// While dragged sideways: the stop under the finger, with its actual consequence.
    private func liveStep(_ step: MissionStep, dx: CGFloat) -> MissionStep {
        var s = step
        s.difficulty = FoilStop.at(FoilStop.index(step.difficulty) + Int((dx / 70).rounded()))
        return s
    }

    /// A layer seen edge-on: only its lip shows, with its number cut into the edge, its tool's
    /// contour and its three stop notches (the chosen one cut through).
    private func lip(_ step: MissionStep, index i: Int, height h: CGFloat) -> some View {
        let d = depth(i)
        let inset = CGFloat(d) * 6
        let shade = 1 - d * 0.14
        // The part not covered by the layer above it.
        let visibleTop = i == 0 ? 0 : FoilChainLayout.overlap
        let mid = visibleTop + (h - visibleTop - (i + 1 == activeIndex ? FoilChainLayout.overlap : 0)) / 2
        // The notch sits exactly where the crease reaches this lip's edge.
        let lipX = creaseX(slabs.indices.contains(i) ? slabs[i].top : contact.y)
        return ZStack(alignment: .topLeading) {
            FoilLipShape(notch: FoilStop.index(step.difficulty), creaseX: lipX - 12 - inset)
                .fill(LinearGradient(colors: [Color(red: 0.29 * shade, green: 0.25 * shade, blue: 0.36 * shade), FoilInk.violetDeep],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(FoilLipShape(notch: FoilStop.index(step.difficulty), creaseX: lipX - 12 - inset)
                    .stroke(LinearGradient(colors: [FoilInk.bone.opacity(0.5 * shade), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.8), radius: 3, y: 2)
                .frame(width: size.width - 24 - inset * 2, height: h)
                .offset(x: 12 + inset)
            HStack(spacing: 8) {
                Text("\(i + 1)").font(.foilMono(14, .semibold)).engraved(FoilInk.bone).creaseKeepOut()
                FoilRecess(kind: step.kind)
                    .stroke(FoilInk.bone.opacity(0.55), lineWidth: 1)
                    .frame(width: 26, height: 14)
                    .creaseKeepOut()
                // The closed lip is engraved with its mission and stop.
                Text(FoilSpec.name(step.kind)).font(.foil(13, .medium)).engraved(FoilInk.bone).creaseKeepOut()
                Text(FoilStop.title(step.difficulty)).font(.foil(10.5)).engraved(FoilInk.boneDim).creaseKeepOut()
            }
            .lineLimit(1)
            .frame(width: size.width - 70 - inset * 2, alignment: .leading)
            .opacity(textIn ? 1 : 0)
            .position(x: size.width / 2 + 8, y: mid)
        }
        .frame(width: size.width, height: h, alignment: .topLeading)
        .modifier(FoilLayerCrease(space: "layer\(i)") { layerCrease(top: slabTop(i), height: h, marks: $0) })
        .contentShape(.rect)
        .onTapGesture { withAnimation(.spring(response: 0.42, dampingFraction: 1)) { active = i; capturing = nil; scanning = nil } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Layer \(i + 1): \(FoilSpec.name(step.kind)), \(FoilStop.title(step.difficulty)), \(FoilSpec.consequence(step))")
        .accessibilityHint("Turns this layer toward you.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { active = i }
        .accessibilityAction(named: "Move earlier") { move(i, to: i - 1) }
        .accessibilityAction(named: "Move later") { move(i, to: i + 1) }
        .accessibilityAction(named: "Lift clear") { remove(i) }
    }

    /// The layer in use, turned toward the reader: its name and setting engraved along the top, what
    /// it will ask pressed into the face itself from lip to lip (no inset, no form), and its three
    /// stops cut into its lower edge. Only a camera or scanner gets an aperture: a real hole
    /// through the layer, looking out.
    private func activeLayer(_ step: MissionStep, index i: Int, live: MissionStep, demonstrating: Bool, height h: CGFloat) -> some View {
        let open = looking == i
        let lipX = creaseX(slabs.indices.contains(i) ? slabs[i].top : contact.y)
        let chosen = FoilStop.index(live.difficulty)
        let aperture = open || FoilChainLayout.hasAperture(step.kind)
        return ZStack(alignment: .topLeading) {
            FoilFaceShape(creaseX: lipX - 12, chosen: open ? nil : chosen)
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.31, blue: 0.44), Color(red: 0.22, green: 0.18, blue: 0.29)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(FoilFaceShape(creaseX: lipX - 12, chosen: open ? nil : chosen)
                    .stroke(LinearGradient(colors: [FoilInk.bone.opacity(0.6), .black.opacity(0.8)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
                // The chosen stop's notch is cut through: its walls catch the light.
                .overlay(FoilStopCut(chosen: open ? nil : chosen).stroke(FoilInk.amber.opacity(0.9), lineWidth: 1.4))
                .shadow(color: .black.opacity(0.9), radius: 10, y: 8)
                .frame(width: size.width - 24, height: h)
                .offset(x: 12)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(i + 1)").font(.foilMono(15, .semibold)).engraved(FoilInk.bone).creaseKeepOut()
                    Text(FoilSpec.name(step.kind)).font(.foil(15, .semibold)).engraved().creaseKeepOut()
                    Spacer(minLength: 6)
                    Text(FoilSpec.consequence(live)).font(.foil(12)).engraved(FoilInk.amber)
                        .contentTransition(.numericText())
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .creaseKeepOut()
                }
                .padding(.horizontal, 14)
                Group {
                    if aperture {
                        // A real aperture through the layer: the dark beyond it, its cut walls lit
                        // below and shadowed above.
                        ZStack {
                            Rectangle().fill(FoilInk.night)
                            opening(step, live: live, index: i, demonstrating: demonstrating)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .clipShape(.rect(cornerRadius: 3))
                            RoundedRectangle(cornerRadius: 3)
                                .strokeBorder(LinearGradient(colors: [.black, FoilInk.bone.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                                .allowsHitTesting(false)
                        }
                        .clipShape(.rect(cornerRadius: 3))
                        .creaseAperture()
                        .padding(.horizontal, 14)
                    } else {
                        // Pressed into the face itself, from one lip to the other.
                        opening(step, live: live, index: i, demonstrating: demonstrating)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 2)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 34, maxHeight: .infinity)
                if open {
                    lookingControls(step, index: i).padding(.horizontal, 14)
                } else {
                    stops(live, index: i)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, open ? 8 : 0)
            .frame(width: size.width, height: h, alignment: .topLeading)
            .opacity(textIn ? 1 : 0)
        }
        // Its stretch of the crease is drawn on it, before it tilts: crease and notch move as one.
        .modifier(FoilLayerCrease(space: "layer\(i)") { layerCrease(top: slabTop(i), height: h, marks: $0) })
        .rotation3DEffect(.degrees(textIn ? 0 : -24), axis: (x: 1, y: 0, z: 0), anchor: .top, perspective: 0.5)
        .contentShape(.rect)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Layer \(i + 1): \(FoilSpec.name(step.kind)), \(FoilStop.title(step.difficulty)), \(FoilSpec.consequence(step))")
        .accessibilityAdjustableAction { dir in setStop(i, FoilStop.index(step.difficulty) + (dir == .increment ? 1 : -1)) }
        .accessibilityAction(named: "Move earlier") { move(i, to: i - 1) }
        .accessibilityAction(named: "Move later") { move(i, to: i + 1) }
        .accessibilityAction(named: "Lift clear") { remove(i) }
    }

    /// The three stops, cut into the turned layer's lower edge: each label engraved just above its
    /// own notch, the chosen notch cut through and lit. Each third of the edge takes its stop.
    private func stops(_ live: MissionStep, index i: Int) -> some View {
        let chosen = FoilStop.index(live.difficulty)
        return HStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { k in
                Button { setStop(i, k); FoilHaptics.detent() } label: {
                    Text(FoilStop.title(FoilStop.at(k))).font(.foil(11, k == chosen ? .semibold : .medium))
                        .engraved(k == chosen ? FoilInk.amber : FoilInk.boneDim)
                        .creaseKeepOut()
                        .frame(maxWidth: .infinity, minHeight: 38, alignment: .top)
                        .contentShape(.rect)
                        .foilHitSlop(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(FoilStop.title(FoilStop.at(k)))
                .accessibilityAddTraits(k == chosen ? .isSelected : [])
            }
        }
        .padding(.horizontal, 2)
        .frame(height: 38)
    }

    /// While the opening looks out: the controls sit on the layer below the opening, never over it.
    @ViewBuilder
    private func lookingControls(_ step: MissionStep, index i: Int) -> some View {
        if capturing == i {
            let ref = step.photoID ?? sheet.draft?.config.photoID
            HStack(spacing: 10) {
                Button { capturing = nil } label: {
                    Text("Keep").font(.foil(12, .semibold)).foregroundStyle(FoilInk.boneDim).foilHitSlop(14)
                }
                .buttonStyle(.plain)
                .creaseKeepOut()
                    .frame(width: 64, alignment: .leading)
                Spacer(minLength: 0)
                Button { shoot(i) } label: {
                    Circle().strokeBorder(FoilInk.bone, lineWidth: 2).frame(width: 44, height: 44)
                        .overlay(Circle().fill(FoilInk.bone.opacity(shooting ? 0.2 : 0.8)).padding(6))
                }
                .creaseKeepOut()
                .accessibilityLabel(ref == nil ? "Take the reference photo" : "Replace the reference photo")
                Spacer(minLength: 0)
                Text(ref == nil ? "the place you'll photograph tomorrow" : "replaces the reference")
                    .font(.foil(9.5)).multilineTextAlignment(.trailing).engraved(FoilInk.bone)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .frame(width: 110, alignment: .trailing)
                    .creaseKeepOut()
            }
            .frame(height: 48)
        } else {
            HStack {
                Text(sheet.draft?.config.registeredCode(at: i) == nil ? "Any readable code wakes you · hold one to require it" : "Hold the code you'll scan tomorrow")
                    .font(.foil(10)).engraved(FoilInk.bone).lineLimit(2).minimumScaleFactor(0.8)
                    .creaseKeepOut()
                Spacer(minLength: 8)
                Button { scanning = nil } label: {
                    Text("Close").font(.foil(12, .semibold)).foregroundStyle(FoilInk.boneDim).foilHitSlop(14)
                }
                .buttonStyle(.plain)
                .creaseKeepOut()
            }
            .frame(height: 40)
        }
    }

    /// The visible insertion point between layers while a tool is carried in.
    @ViewBuilder
    private var insertionPoint: some View {
        if let i = insertion {
            let f = slabs
            let y = i == 0 ? top + FoilChainLayout.room / 2 : (f.indices.contains(i - 1) ? f[i - 1].bottom : top) + FoilChainLayout.room / 2 - FoilChainLayout.overlap / 2
            Rectangle().fill(FoilInk.amber.opacity(0.8)).frame(width: size.width - 40, height: 1.5)
                .shadow(color: FoilInk.amber.opacity(0.6), radius: 4)
                .position(x: size.width / 2, y: y)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private func opening(_ step: MissionStep, live: MissionStep, index: Int, demonstrating: Bool) -> some View {
        if demonstrating {
            // Dragging the difficulty: the live sample's lettering stays protected throughout.
            FoilSample(step: live, guardsInk: true).padding(4)
        } else {
            switch step.kind {
            case .typing:
                if editingPhrase == index {
                    TextField("Phrase", text: $phraseText)
                        .font(.foil(12)).foregroundStyle(FoilInk.bone)
                        .padding(.horizontal, 6)
                        .focused($phraseFocused)
                        // The words being typed (or the placeholder) are kept clear of the crease.
                        .modifier(FoilCreasePhrase(text: phraseText, font: 12, inset: 6))
                        .submitLabel(.done)
                        .onSubmit { commitPhrase(index) }
                        .onChange(of: phraseFocused) { _, f in if !f { commitPhrase(index) } }
                } else {
                    VStack(spacing: 1) {
                        FoilSample(step: step, live: false, guardsInk: true).frame(maxHeight: .infinity)
                        Text("touch to rewrite").font(.foil(8.5)).engraved(FoilInk.boneFaint).creaseKeepOut()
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
                    // The treads span the whole opening.
                    FoilSample(step: step, live: false, guardsInk: true).frame(maxHeight: .infinity)
                    Text("⟷ stretch · 4 pt a step").font(.foil(8.5)).engraved(FoilInk.boneFaint).creaseKeepOut()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 2).onChanged { v in
                    // The count when the finger came down; the whole drag is measured from it.
                    let base = walkBase ?? FoilSpec.walkSteps(sheet.draft?.config.missions[index] ?? step)
                    walkBase = base
                    let n = FoilChainWalk.steps(base: base, dragged: v.translation.width)
                    if n != FoilSpec.walkSteps(sheet.draft?.config.missions[index] ?? step) {
                        FoilHaptics.detent()
                        sheet.updateDraft { $0.config.missions[index].steps = n }
                    }
                }.onEnded { _ in walkBase = nil })
                .accessibilityAdjustableAction { dir in
                    sheet.updateDraft { $0.config.missions[index].steps = FoilSpec.walkSteps(step) + (dir == .increment ? 5 : -5) }
                }
            case .photo:
                photoOpening(step, index: index)
            case .scan:
                scanOpening(index: index)
            default:
                FoilSample(step: step, live: sampling == step.kind, guardsInk: true).padding(4)
            }
        }
    }

    /// Photo: the reference seen through the opening; touch it and the opening looks through the
    /// camera in place, where the picture is taken (or replaced).
    @ViewBuilder
    private func photoOpening(_ step: MissionStep, index: Int) -> some View {
        let ref = step.photoID ?? sheet.draft?.config.photoID
        if capturing == index {
            FoilCameraFeed(camera: camera)
                // Covered (or shown again): the capture in flight is void either way, and the
                // camera stops while covered.
                .background(FoilCoverProbe(watch: cameraWatch) { covered in
                    lease.revoke()
                    runCamera(cameraLife.setCovered(covered))
                })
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

    /// Scan: any readable code by default; a registered code's observed modules raised in the
    /// opening. Touch it and the opening holds the scanner in place.
    @ViewBuilder
    private func scanOpening(index: Int) -> some View {
        let config = sheet.draft?.config
        let code = config?.registeredCode(at: index)
        if scanning == index {
            if FoilScanner.isAvailable {
                let claim = claimCapture(index)
                FoilScanner(onValue: { v in
                    // Only the opening that still owns the camera writes, and only into its own layer.
                    // (This closure is renewed on every update, so `claim` is the current one.) A
                    // linear code is registered only with its bars: until a still has read them the
                    // opening keeps looking.
                    let owns = claim.map(ownsCapture) ?? false
                    guard FoilScanSetup.outcome(v, owns: owns) == .register, let v else { return }
                    FoilHaptics.knock()
                    sheet.updateDraft { $0.config.register(v, at: index) }
                    scanning = nil
                }, visible: scanning == index && looking == index)
            } else {
                ZStack {
                    FoilInk.night
                    #if DEBUG
                    Button("Hold the stand-in code") {
                        if let v = FoilCode.standIn() { sheet.updateDraft { $0.config.register(v, at: index) } }
                        scanning = nil
                    }
                    .font(.foil(11)).foregroundStyle(FoilInk.amber)
                    #endif
                }
            }
        } else {
            HStack(spacing: 8) {
                if let code {
                    // Embossed only for a code the camera actually observed.
                    FoilRaisedCode(code: code).frame(width: 52, height: 44).creaseKeepOut()
                } else {
                    // Quiet, unregistered: an empty receiving lip cut into the face, waiting for a code.
                    FoilReceivingLip().frame(width: 64, height: 40).creaseKeepOut()
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(code == nil ? "Any readable code" : "this code only").font(.foil(10, .semibold)).engraved(FoilInk.bone)
                    Text(code == nil ? "touch to require one" : "touch to replace").font(.foil(9)).engraved(FoilInk.boneDim)
                }
                .creaseKeepOut()
                if code != nil {
                    Button { sheet.updateDraft { $0.config.register(nil, at: index) } } label: {
                        Text("Any code").font(.foil(10, .semibold)).foregroundStyle(FoilInk.boneDim).foilHitSlop(14)
                    }
                    .buttonStyle(.plain)
                    .creaseKeepOut()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { capturing = nil; scanning = index }
        }
    }

    private func runCamera(_ a: FoilCaptureLifecycle.Action) {
        switch a {
        case .start: camera.start()
        case .stop: camera.stop()
        case .none: break
        }
    }

    /// What owns the camera for layer `index` now (nil: its opening is not the one looking out).
    private func claimCapture(_ index: Int) -> FoilCaptureOwnership.Claim? {
        guard looking == index, steps.indices.contains(index) else { return nil }
        return FoilCaptureOwnership.Claim(session: cameraGate.session, opening: lease.generation, layer: index, step: steps[index])
    }

    private func ownsCapture(_ c: FoilCaptureOwnership.Claim) -> Bool {
        FoilCaptureOwnership.holds(c, session: cameraGate.session, foreground: cameraGate.active, opening: lease.generation,
                                   looking: looking, steps: steps)
    }

    private func shoot(_ index: Int) {
        guard !shooting, cameraGate.active, cameraWatch.uncovered, let claim = claimCapture(index) else { return }
        shooting = true
        // Read through references: they still answer once the chain has been dismissed.
        let lease = lease, sheet = sheet, watch = cameraWatch
        // Asked at that instant: the lease, the claim, AND whether the opening is on screen with
        // nothing over it now (a cover after the last display tick still counts).
        func owns() -> Bool {
            FoilSetupCapture.mayKeep(claimOpening: claim.opening, lease: lease.generation, owns: ownsCapture(claim), uncovered: watch.uncovered)
        }
        camera.capture { image in
            Task { @MainActor in
                defer { shooting = false }
                // Taken by an opening that has since been covered, replaced or dismissed, or before
                // the app left the foreground: void, never decoded or saved.
                guard owns() else { return }
                var image = image
                #if DEBUG
                if image == nil, DebugScene.fakeCamera { image = FoilPhoto.standIn() }
                #endif
                // Asked again immediately before saving: saved only if both the picture and its
                // feature print read back.
                guard let image, owns(), let id = await PhotoStore.save(image) else { FoilHaptics.slip(); return }
                guard PhotoStore.readable(id) else { PhotoStore.delete(id); FoilHaptics.slip(); return }
                // And immediately before it replaces the reference: lost ownership while it was
                // being saved (closed, covered, replaced, dismissed), it is not this opening's picture.
                guard owns() else { PhotoStore.delete(id); return }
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
        // 10 pt before a layer moves: a tap on a layer (turning it) that wanders a little stays a tap.
        DragGesture(minimumDistance: 10, coordinateSpace: .named("contact"))
            .onChanged { v in
                guard looking == nil else { return }
                var axis = layerDrag?.axis
                // Only the turned layer slides between its stops; any layer moves vertically.
                if axis == nil { axis = abs(v.translation.width) > abs(v.translation.height) && i == activeIndex ? .horizontal : .vertical }
                let old = layerDrag?.offset.width ?? 0
                if axis == .horizontal, Int((old / 70).rounded()) != Int((v.translation.width / 70).rounded()) { FoilHaptics.detent() }
                layerDrag = (i, v.translation, axis)
            }
            .onEnded { v in
                defer { withAnimation(.snappy) { layerDrag = nil } }
                guard let axis = layerDrag?.axis else { return }
                if axis == .horizontal {
                    setStop(i, FoilStop.index(steps[i].difficulty) + Int((v.translation.width / 70).rounded()))
                } else {
                    let f = slabs
                    guard f.indices.contains(i) else { return }
                    let y = f[i].top + f[i].height / 2 + v.translation.height
                    // Lifted clear of the gap (through either face): removed.
                    if y > restBottom + 10 || y < gapTop - 10 { remove(i); return }
                    move(i, to: FoilChainLayout.index(at: y, slabs: f))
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
        active = j
    }

    private func remove(_ i: Int) {
        guard steps.indices.contains(i) else { return }
        FoilHaptics.slip()
        capturing = nil; scanning = nil
        sheet.updateDraft { $0.config.missions.remove(at: i) }
        active = min(active, max(steps.count - 1, 0))
    }

    private func insert(_ kind: MissionKind, at index: Int) {
        guard steps.count < AlarmConfig.maxMissions else { FoilHaptics.slip(); return }
        FoilHaptics.knock()
        let at = min(max(index, 0), steps.count)
        sheet.updateDraft { $0.config.missions.insert(MissionStep(kind: kind, difficulty: .normal), at: min(at, $0.config.missions.count)) }
        // The new layer turns toward the reader.
        withAnimation(.spring(response: 0.42, dampingFraction: 1)) { active = at }
    }

    // MARK: The wake-up check: a return fold attached once to the last layer's rendered edge

    private var foldGeometry: FoilReturnFold.Geometry {
        let minutes = sheet.draft?.config.wakeCheckMinutes ?? 0
        // The final layer's lower edge as drawn (it already carries any insertion room), or the
        // waking face's lower surface when the gap is empty.
        let exitY = slabs.last?.bottom ?? top
        let pulled = checkDrag ?? FoilWakeCheck.distance(forMinutes: minutes)
        let x0 = steps.isEmpty ? size.width - 30 : (activeIndex == steps.count - 1 ? size.width - 30 : size.width - 30 - CGFloat(depth(steps.count - 1)) * 6)
        return FoilReturnFold.geometry(exitY: exitY, rightEdge: x0, pulled: pulled, caption: captionSize)
    }

    private var returnFold: some View {
        let minutes = sheet.draft?.config.wakeCheckMinutes ?? 0
        let pulled = checkDrag ?? FoilWakeCheck.distance(forMinutes: minutes)
        let m = FoilWakeCheck.minutes(forDistance: pulled)
        let g = foldGeometry
        return ZStack(alignment: .topLeading) {
            // The fold grows out of the final layer's lower edge, curling back toward the waking side.
            Path { p in
                p.move(to: g.start)
                p.addQuadCurve(to: g.end, control: g.control)
            }
            .stroke(FoilInk.bone.opacity(m > 0 ? 0.7 : 0.3), style: StrokeStyle(lineWidth: m > 0 ? 3 : 1.5, lineCap: .round))
            .allowsHitTesting(false)
            VStack(alignment: .trailing, spacing: 1) {
                Text(FoilWakeCheck.label(m)).font(.foil(11, .semibold))
                Text(m > 0 ? "push it back to retract" : "pull down 3–30 min for a check").font(.foil(9)).opacity(0.7)
            }
            .engraved(m > 0 ? FoilInk.bone : FoilInk.boneFaint)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { captionSize = $0 }
            .position(x: g.caption.midX, y: g.caption.midY)
            .opacity(textIn ? 1 : 0)
            // The grip: the fold and its caption together.
            Rectangle().fill(.clear)
                .frame(width: g.caption.width + g.curl.width + 20, height: max(g.curl.height, g.caption.height) + 20)
                .contentShape(.rect)
                .position(x: (g.caption.minX + g.curl.maxX) / 2, y: (min(g.curl.minY, g.caption.minY) + max(g.curl.maxY, g.caption.maxY)) / 2)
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
                .accessibilityElement()
                .accessibilityLabel("Wake-up check")
                .accessibilityValue(FoilWakeCheck.label(minutes))
                .accessibilityAdjustableAction { dir in
                    let next = minutes == 0 ? (dir == .increment ? 3 : 0) : min(max(minutes + (dir == .increment ? 1 : -1), 0), 30)
                    sheet.updateDraft { $0.config.wakeCheckMinutes = next < 3 ? 0 : next }
                }
        }
        .opacity(Double(opened))
    }

    // MARK: The tooling plate

    private var cellSize: CGSize { CGSize(width: (size.width - 40) / 3 - 8, height: 44) }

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

    /// One plate with nine sockets cut into it, each to its own tool's contour, every tool seated
    /// in its socket. Sweep a finger across them to feel (and see) each one; lift one off the plate
    /// to carry it to an insertion point: it keeps its contour and leaves its socket empty. The
    /// tool is chosen the moment it starts lifting.
    private var plate: some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(LinearGradient(colors: [Color(red: 0.25, green: 0.21, blue: 0.31), FoilInk.violetDeep], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) { Rectangle().fill(FoilInk.bone.opacity(0.35)).frame(height: 0.8) }
                .frame(width: size.width, height: size.height - plateTop)
                .position(x: size.width / 2, y: (plateTop + size.height) / 2)
            Text(steps.count >= AlarmConfig.maxMissions ? "Four layers fill the gap · lift one clear first" : "Sweep across the tools · lift one up into the gap")
                .font(.foil(10)).engraved(FoilInk.boneFaint)
                .position(x: size.width / 2, y: plateTop + 14)
            ForEach(Array(FoilSpec.plate.enumerated()), id: \.element) { i, kind in
                let on = sampling == kind
                let lifted = dragKind == kind
                ZStack {
                    // The socket: cut to the tool's contour, shadowed upper lip, lit lower lip.
                    FoilRecess(kind: kind).fill(Color.black.opacity(lifted ? 0.7 : 0.5))
                    FoilRecess(kind: kind).stroke(LinearGradient(colors: [.black, FoilInk.bone.opacity(lifted ? 0.4 : 0.2)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    if !lifted {
                        FoilTool(kind: kind, live: on)
                            .padding(2)
                            .offset(y: on ? -1.5 : 0)
                    }
                }
                .frame(width: cellSize.width, height: cellSize.height)
                .position(cellCenter(i))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(FoilSpec.name(kind))
                .accessibilityHint("Draws this tool into the gap after the last layer.")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { insert(kind, at: steps.count) }
            }
        }
        // Only the plate itself takes the sweep; the gap above keeps its own touches.
        .contentShape(FoilPlateArea(plateTop: plateTop))
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("contact"))
            .onChanged { v in
                guard v.startLocation.y > plateTop else { return }
                if dragKind == nil {
                    if let from = liftFrom, FoilChainLift.isLifting(from: from, to: v.location), let s = sampling {
                        // Lifting has started: this tool comes away with the finger, whatever
                        // sockets it passes on the way up.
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

/// Stretching a Walk layer: the whole drag is measured from the count at touch-down, so every
/// 4 pt is exactly one step however the drag goes.
enum FoilChainWalk {
    static let pointsPerStep: CGFloat = 4
    static func steps(base: Int, dragged dx: CGFloat) -> Int {
        let n = base + Int((dx / pointsPerStep).rounded(.towardZero))
        return min(max(n, FoilSpec.walkRange.lowerBound), FoilSpec.walkRange.upperBound)
    }
}

/// Where each layer sits in the gap: lips overlapping like shingles, the turned layer taking the
/// rest of the room. Pure, so the composition can be tested.
enum FoilChainLayout {
    /// A layer seen edge-on.
    static let lip: CGFloat = 44
    /// How far neighbouring lips overlap.
    static let overlap: CGFloat = 12
    /// Room opened for a carried tool at its insertion point.
    static let room: CGFloat = 26
    static let maxActive: CGFloat = 236
    static let minActive: CGFloat = 132
    /// A layer looking out through its opening needs room for the feed and its controls below it.
    static let minLooking: CGFloat = 206

    struct Slab: Equatable {
        var top: CGFloat
        var height: CGFloat
        var bottom: CGFloat { top + height }
    }

    /// The working content each turned layer actually needs in its opening: the equation, the
    /// phrase, the treads, the tiles… at a size that spans the opening, and no more.
    static func openingHeight(_ kind: MissionKind) -> CGFloat {
        switch kind {
        case .math: return 50
        case .typing: return 46
        case .walk: return 58
        case .shake, .none: return 42
        case .memory, .order: return 54
        case .photo: return 112
        case .scan: return 92
        }
    }

    /// The camera's layer has a real aperture through it (the reference seen through it); a scanner opens
    /// one only while it looks out. Every other kind is pressed into the face itself, lip to lip.
    static func hasAperture(_ kind: MissionKind) -> Bool { kind == .photo }

    /// One stop's notch in the turned face's lower edge (face-local x of its centre): deeper for a
    /// harder stop, the chosen one cut through. The three sit under their labels, one per third.
    static func stopNotch(_ k: Int, chosen: Int, faceWidth w: CGFloat) -> (center: CGFloat, width: CGFloat, depth: CGFloat) {
        let k = min(max(k, 0), 2)
        let center = 2 + (w - 4) * (CGFloat(k) + 0.5) / 3
        let depth: CGFloat = 4 + CGFloat(k) * 3 + (k == chosen ? 9 : 0)
        return (center, 22 + CGFloat(k) * 2, depth)
    }

    /// How much deeper each stop pushes the turned layer's lower edge into the gap.
    static let stopStep: CGFloat = 12
    static func stopDepth(_ stop: Int) -> CGFloat { CGFloat(min(max(stop, 0), 2)) * stopStep }

    /// The turned layer sized to its working content: its heading, the opening, its stops, and
    /// the depth its chosen stop pushes it.
    static func turnedHeight(_ kind: MissionKind, stop: Int) -> CGFloat {
        22 + 6 + openingHeight(kind) + 6 + 30 + 18 + stopDepth(stop)
    }

    /// Where tonight's face comes to rest: at its limit just above the tooling plate, whatever the
    /// stack needs. The room between is the last layer's ruled underside, never a blank band.
    static func eveningEdge(limit: CGFloat) -> CGFloat { limit }

    /// Minutes from now (as the alarm is set) to the draft's own resolved occurrence: its next
    /// selected weekday, or its date, not merely the next time the clock shows `hour:minute`.
    /// The open draft: measured to the same resolved occurrence `Set` will save (a one-off's date as
    /// it is being moved, not the date it had when the draft was opened).
    static func nightMinutes(to draft: FoilDraft, now: Date, calendar: Calendar = .current) -> Int {
        nightMinutes(to: draft.resolved(now: now, calendar: calendar), now: now, calendar: calendar)
    }

    static func nightMinutes(to config: AlarmConfig, now: Date, calendar: Calendar = .current) -> Int {
        let next = WakePlanner.nextOccurrence(of: config, after: now, calendar: calendar)
            ?? WakePlanner.nextDate(hour: config.hour, minute: config.minute, after: now, calendar: calendar)
        guard let next else { return 0 }
        return max(Int((next.timeIntervalSince(now) / 60).rounded(.up)), 1)
    }

    static func nightLabel(_ minutes: Int) -> String {
        let d = minutes / 1440, h = (minutes % 1440) / 60, m = minutes % 60
        var parts: [String] = []
        if d > 0 { parts.append("\(d) d") }
        if h > 0 { parts.append("\(h) h") }
        if m > 0 || parts.isEmpty { parts.append("\(m) min") }
        return parts.joined(separator: " ") + " back to tonight"
    }

    /// The exposed underside's rules between the last layer's edge `y0` and tonight's face `y1`:
    /// one per ten minutes of the night, closing up toward tonight as the underside recedes, every
    /// sixth (each hour) marked. Strictly between the two edges.
    static func underside(from y0: CGFloat, to y1: CGFloat, minutes: Int) -> [(y: CGFloat, hour: Bool)] {
        let span = y1 - y0
        guard span > 8 else { return [] }
        let n = max(minutes / 10, 1)
        // Never closer than 2.5 pt: a long night thins its rules rather than turning them grey.
        let stride = max(1, Int((CGFloat(n) / (span / 2.5)).rounded(.up)))
        var out: [(y: CGFloat, hour: Bool)] = []
        var k = stride
        while k < n {
            let u = CGFloat(k) / CGFloat(n)
            let y = y0 + span * (1 - pow(1 - u, 1.5))
            if y > y0 + 2, y < y1 - 2 { out.append((y, (n - k) % 6 == 0)) }
            k += stride
        }
        return out
    }

    /// The tooling plate takes touches only on itself (everything above it stays the gap's).
    static func plateHit(_ p: CGPoint, plateTop: CGFloat, size: CGSize) -> Bool {
        p.y >= plateTop && p.y <= size.height && p.x >= 0 && p.x <= size.width
    }

    static func slabs(count n: Int, active: Int, top: CGFloat, bottom: CGFloat, insertion: Int? = nil, looking: Bool = false,
                      activeHeight: CGFloat? = nil) -> [Slab] {
        guard n > 0 else { return [] }
        let a = min(max(active, 0), n - 1)
        let avail = bottom - top - (insertion != nil ? room : 0)
        let rest = avail - CGFloat(n - 1) * (lip - overlap)
        let h: CGFloat = {
            if looking { return max(rest, minLooking) }
            // Sized to its content when that is known; it never takes more than the room there is.
            if let activeHeight { return min(activeHeight, max(rest, lip)) }
            return min(max(rest, minActive), maxActive)
        }()
        var out: [Slab] = []
        var y = top + (insertion == 0 ? room : 0)
        for i in 0..<n {
            let height = i == a ? h : lip
            out.append(Slab(top: y, height: height))
            y += height - overlap
            if insertion == i + 1, i + 1 < n { y += room }
        }
        return out
    }

    /// A frame carried with the opening: everything grows out of the contact's height.
    static func opened(_ s: Slab, about cy: CGFloat, by f: CGFloat) -> Slab {
        Slab(top: cy + (s.top - cy) * f, height: s.height * f)
    }

    /// The insertion point nearest `y`: before the first layer, between two, or after the last.
    static func insertion(at y: CGFloat, slabs: [Slab], top: CGFloat) -> Int {
        var bounds = [top]
        for s in slabs { bounds.append(s.bottom - overlap / 2) }
        return bounds.indices.min { abs(bounds[$0] - y) < abs(bounds[$1] - y) } ?? 0
    }

    /// The layer whose frame is nearest `y` (where a layer dragged vertically lands).
    static func index(at y: CGFloat, slabs: [Slab]) -> Int {
        slabs.indices.min { abs(slabs[$0].top + slabs[$0].height / 2 - y) < abs(slabs[$1].top + slabs[$1].height / 2 - y) } ?? 0
    }

    /// How far a graduation bends into the crease at `x`: drawn down into the fold, deepest on the
    /// fold line, easing back to flat about 18 pt either side.
    static func ruleBend(x: CGFloat, creaseX: CGFloat) -> CGFloat {
        let u = (x - creaseX) / 9
        return 3.2 * exp(-u * u)
    }

    /// The crease's visible stretches from `y0` to `y1`, broken exactly where its own path runs
    /// inside any of `rects` (a slanted fold passing beside a word keeps going).
    static func creaseRuns(from y0: CGFloat, to y1: CGFloat, outside rects: [CGRect], x: (CGFloat) -> CGFloat) -> [ClosedRange<CGFloat>] {
        guard y1 > y0 else { return [] }
        var runs: [ClosedRange<CGFloat>] = []
        var start: CGFloat?
        var y = y0
        while true {
            let inside = rects.contains { $0.contains(CGPoint(x: x(y), y: y)) }
            if inside, let s = start { if y - s > 1 { runs.append(s...y) }; start = nil }
            if !inside, start == nil { start = y }
            if y >= y1 { break }
            y = min(y + 1, y1)
        }
        if let s = start, y1 - s > 1 { runs.append(s...y1) }
        return runs
    }

    /// Where the crease crosses an aperture's rim (entering or leaving it): the point on the rim and
    /// the rim's inward direction.
    struct RimCrossing: Equatable {
        var point: CGPoint
        var inward: CGVector
    }

    static func rimCrossings(from y0: CGFloat, to y1: CGFloat, apertures: [CGRect], x: (CGFloat) -> CGFloat) -> [RimCrossing] {
        var out: [RimCrossing] = []
        for a in apertures {
            var was: Bool?
            var y = y0
            while y <= y1 {
                let p = CGPoint(x: x(y), y: y)
                let inside = a.contains(p)
                if let w = was, w != inside {
                    // The rim nearest the crossing, and which way is into the aperture.
                    let d = [(abs(p.y - a.minY), CGVector(dx: 0, dy: 1), CGPoint(x: p.x, y: a.minY)),
                             (abs(p.y - a.maxY), CGVector(dx: 0, dy: -1), CGPoint(x: p.x, y: a.maxY)),
                             (abs(p.x - a.minX), CGVector(dx: 1, dy: 0), CGPoint(x: a.minX, y: p.y)),
                             (abs(p.x - a.maxX), CGVector(dx: -1, dy: 0), CGPoint(x: a.maxX, y: p.y))].min { $0.0 < $1.0 }!
                    out.append(RimCrossing(point: d.2, inward: d.1))
                }
                was = inside
                y += 1
            }
        }
        return out
    }

    /// The nick the fold leaves in a rim: a small V cut into it from the crossing point.
    static func rimNotch(_ c: RimCrossing) -> [CGPoint] {
        let along = CGVector(dx: -c.inward.dy, dy: c.inward.dx)
        let w: CGFloat = 5, d: CGFloat = 4
        return [CGPoint(x: c.point.x - along.dx * w, y: c.point.y - along.dy * w),
                CGPoint(x: c.point.x + c.inward.dx * d, y: c.point.y + c.inward.dy * d),
                CGPoint(x: c.point.x + along.dx * w, y: c.point.y + along.dy * w)]
    }

    /// The crease's visible stretches from `y0` to `y1`, broken where it would cross `avoid`.
    static func creaseRuns(from y0: CGFloat, to y1: CGFloat, avoidingAll avoid: [CGRect], x: (CGFloat) -> CGFloat) -> [ClosedRange<CGFloat>] {
        var runs = [y0...y1]
        for r in avoid {
            runs = runs.flatMap { creaseRuns(from: $0.lowerBound, to: $0.upperBound, avoiding: r, x: x) }
        }
        return runs
    }

    static func creaseRuns(from y0: CGFloat, to y1: CGFloat, avoiding avoid: CGRect, x: (CGFloat) -> CGFloat) -> [ClosedRange<CGFloat>] {
        let lo = max(avoid.minY, y0), hi = min(avoid.maxY, y1)
        guard lo < hi else { return [y0...y1] }
        // It crosses the rect's band only where its x falls inside the rect.
        let crosses = stride(from: lo, through: hi, by: 2).contains { avoid.minX...avoid.maxX ~= x($0) }
        guard crosses else { return [y0...y1] }
        return [y0...max(lo, y0), min(hi, y1)...y1].filter { $0.upperBound - $0.lowerBound > 1 }
    }

    /// The person's own crease through the contact: it leaves along their recorded skid (`skid`,
    /// in points), leaning the way the finger slid and bending as far as it slid across, so no two
    /// people's creases run the same way. A still press gives a plain vertical fold.
    static func creaseX(at y: CGFloat, contact: CGPoint, width: CGFloat, skid: CGVector = .zero) -> CGFloat {
        let d = y - contact.y
        let lean = max(min(skid.dx / (abs(skid.dy) + 24), 0.6), -0.6)
        let curl = max(min(skid.dy / 20, 1), -1) * 0.0011
        return min(max(contact.x + d * lean + curl * d * abs(d), 30), width - 30)
    }

    /// The crease sampled along its own path (it bends): points every few points from `y0` to `y1`.
    static func creasePoints(_ r: ClosedRange<CGFloat>, x: (CGFloat) -> CGFloat) -> [CGPoint] {
        let n = max(Int((r.upperBound - r.lowerBound) / 4), 1)
        return (0...n).map { k in
            let y = r.lowerBound + (r.upperBound - r.lowerBound) * CGFloat(k) / CGFloat(n)
            return CGPoint(x: x(y), y: y)
        }
    }

    /// The crease's last stretch across the plate: from its nick at the plate's edge into the top of
    /// the socket the turned layer's tool came from, so the fold ends where the tool lives. It keeps to
    /// the plate's open lanes (the strip above the first row, the gutters between columns and the gap
    /// above the socket's row) and never runs across another tool.
    static func socketRun(from nick: CGPoint, to socketTop: CGPoint, laneTop: CGFloat, gutters: [CGFloat]) -> [CGPoint] {
        guard socketTop.y - laneTop > 10, let g = gutters.min(by: {
            abs($0 - nick.x) + abs($0 - socketTop.x) < abs($1 - nick.x) + abs($1 - socketTop.x)
        }) else {
            return [nick, CGPoint(x: nick.x, y: socketTop.y), socketTop]
        }
        return [nick, CGPoint(x: nick.x, y: laneTop), CGPoint(x: g, y: laneTop), CGPoint(x: g, y: socketTop.y), socketTop]
    }
}

/// The wake-up check's return fold, attached to the last layer's rendered lower edge, and its
/// caption kept clear of the stroke on the waking side.
enum FoilReturnFold {
    static let reserve: CGFloat = 96

    struct Geometry {
        var start: CGPoint
        var control: CGPoint
        var end: CGPoint
        /// The stroke's bounds (with its width).
        var curl: CGRect
        var caption: CGRect
    }

    static func geometry(exitY: CGFloat, rightEdge x0: CGFloat, pulled: Double, caption: CGSize) -> Geometry {
        let room = reserve - 34
        let h = CGFloat(min(max(pulled, 0) / (FoilWakeCheck.distance(forMinutes: 30) + 10), 1)) * room
        let start = CGPoint(x: x0, y: exitY)
        let end = CGPoint(x: x0 - 14 - h * 1.1, y: exitY + 8 + h)
        let control = CGPoint(x: x0 + 8, y: exitY + 8 + h)
        let curl = CGRect(x: end.x - 2, y: exitY - 2, width: x0 + 6 - end.x, height: end.y - exitY + 4)
        // The caption ends 10 pt short of the curl's nearest point, level with the fold's tip but
        // never above the layer's edge nor below the reserved room.
        let w = caption.width, ch = caption.height
        var y = end.y - ch / 2
        y = min(max(y, exitY + 6), exitY + reserve - ch)
        let cap = CGRect(x: curl.minX - 10 - w, y: y, width: w, height: ch)
        return Geometry(start: start, control: control, end: end, curl: curl, caption: cap)
    }
}

/// One of the two bounding faces seen edge-on, with the crease kept in its surface.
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
                FoilCreasedEdge(edge: edge, creaseX: creaseX, dip: dip, fillsAbove: waking, lineOnly: true)
                    .stroke(FoilInk.bone.opacity(waking ? 0.5 : 0.32), lineWidth: 0.9)
                FoilCreasedEdge(edge: edge + (waking ? 6 : -6), creaseX: creaseX, dip: dip, fillsAbove: waking, lineOnly: true)
                    .stroke(Color.black.opacity(0.5), lineWidth: 10)
                    .blur(radius: 5)
                    .mask(shape.inverse(in: geo.size))
            }
        }
        .allowsHitTesting(false)
    }
}

/// A face's edge across the screen with the crease dipping at `creaseX`.
private struct FoilCreasedEdge: Shape {
    var edge: CGFloat
    var creaseX: CGFloat
    var dip: CGFloat
    var fillsAbove: Bool
    var lineOnly = false

    func y(_ x: CGFloat) -> CGFloat {
        let u = (x - creaseX) / 46
        return edge + (fillsAbove ? dip : -dip) * exp(-u * u)
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: y(rect.minX)))
        var x = rect.minX
        while x <= rect.maxX { p.addLine(to: CGPoint(x: x, y: y(x))); x += 3 }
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

/// A layer's lip: a sheet edge with three stop notches cut into its right end (the chosen one
/// cut through) and a small V where the crease folds it.
private struct FoilLipShape: Shape {
    let notch: Int
    let creaseX: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = rect.maxX, t = rect.minY, b = rect.maxY
        let cx = min(max(creaseX - rect.minX, 20), rect.width - 40)
        p.move(to: CGPoint(x: rect.minX, y: t + 3))
        p.addQuadCurve(to: CGPoint(x: rect.minX + 3, y: t), control: CGPoint(x: rect.minX, y: t))
        // The crease's fold in the lip.
        p.addLine(to: CGPoint(x: cx - 6, y: t))
        p.addLine(to: CGPoint(x: cx, y: t + 3.5))
        p.addLine(to: CGPoint(x: cx + 6, y: t))
        p.addLine(to: CGPoint(x: r, y: t))
        let h = rect.height
        for k in 0..<3 {
            let y0 = t + h * (0.34 + CGFloat(k) * 0.18), y1 = y0 + h * 0.1
            let depth: CGFloat = k == notch ? 10 : 2.5 + CGFloat(k) * 2
            p.addLine(to: CGPoint(x: r, y: y0))
            p.addLine(to: CGPoint(x: r - depth, y: y0 + 1))
            p.addLine(to: CGPoint(x: r - depth, y: y1 - 1))
            p.addLine(to: CGPoint(x: r, y: y1))
        }
        p.addLine(to: CGPoint(x: r, y: b))
        p.addLine(to: CGPoint(x: rect.minX, y: b))
        p.closeSubpath()
        return p
    }
}

/// The turned layer's face: a sheet edge with the crease's fold across its upper edge and the three
/// stops cut up into its lower edge, each deeper for a harder stop, the chosen one cut through.
private struct FoilFaceShape: Shape {
    let creaseX: CGFloat
    /// The chosen stop (nil while the layer looks out: its lower edge carries the controls).
    var chosen: Int? = nil
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r: CGFloat = 3
        let cx = min(max(creaseX - rect.minX, 24), rect.width - 24)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + r))
        p.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: cx - 8, y: rect.minY))
        p.addLine(to: CGPoint(x: cx, y: rect.minY + 5))
        p.addLine(to: CGPoint(x: cx + 8, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        // The lower edge, right to left, with each stop's notch cut up into it.
        if let chosen {
            for k in (0..<3).reversed() {
                let n = FoilChainLayout.stopNotch(k, chosen: chosen, faceWidth: rect.width)
                let x = rect.minX + n.center
                p.addLine(to: CGPoint(x: x + n.width / 2, y: rect.maxY))
                p.addLine(to: CGPoint(x: x + n.width / 2 - n.depth * 0.35, y: rect.maxY - n.depth))
                p.addLine(to: CGPoint(x: x - n.width / 2 + n.depth * 0.35, y: rect.maxY - n.depth))
                p.addLine(to: CGPoint(x: x - n.width / 2, y: rect.maxY))
            }
        }
        p.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// The chosen stop's notch walls, cut through the face's lower edge.
private struct FoilStopCut: Shape {
    let chosen: Int?
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard let chosen else { return p }
        let n = FoilChainLayout.stopNotch(chosen, chosen: chosen, faceWidth: rect.width)
        let x = rect.minX + n.center
        p.move(to: CGPoint(x: x + n.width / 2, y: rect.maxY))
        p.addLine(to: CGPoint(x: x + n.width / 2 - n.depth * 0.35, y: rect.maxY - n.depth))
        p.addLine(to: CGPoint(x: x - n.width / 2 + n.depth * 0.35, y: rect.maxY - n.depth))
        p.addLine(to: CGPoint(x: x - n.width / 2, y: rect.maxY))
        return p
    }
}

/// A working tool: a raised piece cut to its own contour, carrying its sample and name.
struct FoilTool: View {
    let kind: MissionKind
    var live = false
    var lifted = false
    var body: some View {
        ZStack {
            FoilRecess(kind: kind)
                .fill(LinearGradient(colors: [Color(red: 0.34, green: 0.29, blue: 0.42), Color(red: 0.2, green: 0.17, blue: 0.27)],
                                     startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(lifted ? 0.9 : 0.6), radius: lifted ? 9 : 1.5, y: lifted ? 7 : 1)
            FoilRecess(kind: kind)
                .stroke(LinearGradient(colors: [FoilInk.bone.opacity(0.55), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom), lineWidth: 0.9)
            VStack(spacing: 0) {
                // A tool in the palette: no crease crosses it.
                FoilSample(step: MissionStep(kind: kind), live: live, guardsInk: false).frame(height: 22)
                Text(FoilSpec.name(kind)).font(.foil(9.5, .medium)).engraved(live ? FoilInk.bone : FoilInk.boneDim)
            }
        }
        .accessibilityHidden(true)
    }
}

/// A plate recess cut to its impression's own material outline.
struct FoilRecess: Shape {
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
    /// Its drawn lettering is reported as crease keep-out. On by default, so a sample swapped in
    /// mid-gesture (the live sample while the difficulty is dragged) keeps its glyphs protected;
    /// only the tool palette, which no crease crosses, turns it off.
    var guardsInk = true
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !live)) { ctx in
            let t = live ? ctx.date.timeIntervalSinceReferenceDate : 1.3
            Canvas { g, s in
                FoilSample.draw(step, t: t, in: &g, size: s)
            }
        }
        .modifier(FoilCreaseInk(step: step, enabled: guardsInk))
        .accessibilityHidden(true)
    }

    /// Where `draw` puts lettering (an equation, a phrase, a count), in the sample's own space, at
    /// its widest written extent (an equation with its full answer typed in).
    static func inkRects(_ step: MissionStep, size s: CGSize) -> [CGRect] {
        func centred(_ text: String, _ font: UIFont, at p: CGPoint) -> CGRect {
            let m = (text as NSString).size(withAttributes: [.font: font])
            return CGRect(x: p.x - m.width / 2, y: p.y - m.height / 2, width: m.width, height: m.height)
        }
        let mid = CGPoint(x: s.width / 2, y: s.height / 2)
        let d = step.difficulty
        switch step.kind {
        case .math:
            let q = ["3 + 4 =", "18 + 7 =", "6 × 4 − 9 ="][FoilStop.index(d)]
            let a = ["7", "25", "15"][FoilStop.index(d)]
            let size = mathSize("\(q) \(a)", in: s)
            return [centred("\(q) \(a)", .monospacedDigitSystemFont(ofSize: size, weight: .regular), at: mid)]
        case .typing:
            let size = min(max(s.height * 0.42, 10.5), 17)
            return [centred("“\(FoilSpec.phrase(step))”", .systemFont(ofSize: size, weight: .medium), at: mid)]
        case .walk:
            return [centred("\(FoilSpec.walkSteps(step))", .monospacedDigitSystemFont(ofSize: 8, weight: .regular),
                            at: CGPoint(x: s.width - 10, y: s.height - 4))]
        case .none:
            let secs = Int(FoilSpec.holdSeconds(d))
            return [centred("\(secs) s", .monospacedDigitSystemFont(ofSize: 10, weight: .regular), at: mid)]
        case .order:
            let n = FoilSpec.orderCount(d)
            return (0..<n).map { i in
                let x = 8 + (s.width - 16) * CGFloat((i * 7 + 3) % n) / CGFloat(max(n - 1, 1))
                let y = 6 + (s.height - 12) * CGFloat((i * 5 + 1) % 3) / 2
                return centred("\(i + 1)", .monospacedDigitSystemFont(ofSize: 9, weight: .regular), at: CGPoint(x: x, y: y))
            }
        default:
            return []
        }
    }

    /// The equation's type size: as wide as 90% of the face (a monospaced figure is about 0.62 of
    /// its size), no taller than 70% of it, never under 12 pt.
    static func mathSize(_ written: String, in s: CGSize) -> CGFloat {
        max(min(s.height * 0.7, s.width * 0.9 / (0.62 * CGFloat(max(written.count, 1)))), 12)
    }

    static func draw(_ step: MissionStep, t: Double, in g: inout GraphicsContext, size s: CGSize) {
        let c = FoilInk.bone
        let d = step.difficulty
        switch step.kind {
        case .math:
            let q = ["3 + 4 =", "18 + 7 =", "6 × 4 − 9 ="][FoilStop.index(d)]
            let a = ["7", "25", "15"][FoilStop.index(d)]
            let n = Int(t * 2) % 3
            // The equation spans the face it is pressed into, sized to its full written width.
            let size = mathSize("\(q) \(a)", in: s)
            g.draw(Text(n == 0 ? q : "\(q) \(a.prefix(n))").font(.foilMono(size)).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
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
            g.draw(Text(shown.isEmpty ? "“\(phrase)”" : shown).font(.foil(min(max(s.height * 0.42, 10.5), 17))).foregroundStyle(c), at: CGPoint(x: s.width / 2, y: s.height / 2))
        case .walk:
            // Every step as a tread; flattened ones are walked.
            let n = FoilSpec.walkSteps(step)
            // At rest a few are walked so the rest stand as treads; demonstrating, they flatten in turn.
            let flat = t == 1.3 ? n / 4 : Int(t * 8) % (n + 1)
            let pitch = (s.width - 12) / CGFloat(n)
            for i in 0..<n {
                let x = 6 + CGFloat(i) * pitch
                // The treads span the opening's height.
                let h: CGFloat = i < flat ? 3 : s.height * 0.62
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

/// The backup strip's summary: centred under the last impression but kept whole inside the
/// strip (between the held point and the dated rail's margin).
enum FoilBackupStrip {
    static func summaryCenter(end: CGFloat, width: CGFloat, from a: CGFloat, to b: CGFloat) -> CGFloat {
        let lo = min(a, b), hi = max(a, b)
        guard hi - lo > width else { return (lo + hi) / 2 }
        return min(max(end, lo + width / 2), hi - width / 2)
    }
}

/// The tooling plate's touch area: the plate and nothing above it.
struct FoilPlateArea: Shape {
    let plateTop: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: max(plateTop, rect.minY), width: rect.width, height: max(rect.maxY - plateTop, 0)))
    }
}

/// The measured distance between the waking face and tonight's face: a fine dimension line on the
/// margin, closed at both faces, ticked where each layer's edge meets it.
private struct FoilGapMeasure: View {
    let top: CGFloat
    let bottom: CGFloat
    let edges: [CGFloat]
    let layers: Int

    var body: some View {
        let x: CGFloat = 6
        ZStack(alignment: .topLeading) {
            Path { p in
                p.move(to: CGPoint(x: x, y: top + 2)); p.addLine(to: CGPoint(x: x, y: bottom - 2))
                for y in [top + 2, bottom - 2] { p.move(to: CGPoint(x: x - 4, y: y)); p.addLine(to: CGPoint(x: x + 4, y: y)) }
                for y in edges.dropLast() where y > top && y < bottom { p.move(to: CGPoint(x: x, y: y)); p.addLine(to: CGPoint(x: x + 3, y: y)) }
            }
            .stroke(FoilInk.bone.opacity(0.4), lineWidth: 0.7)
            Text(layers == 0 ? "the faces touch" : "\(layers) layer\(layers == 1 ? "" : "s") deep")
                .font(.foil(9)).engraved(FoilInk.boneFaint)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .position(x: x, y: bottom - 46)
                .offset(x: 0)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}


/// An empty slot cut into the turned Scan face: a shadowed upper lip, a lit lower lip that would
/// receive a code, and nothing raised in it until a code is observed.
struct FoilReceivingLip: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 5)
                .fill(LinearGradient(colors: [Color.black.opacity(0.55), Color(red: 0.13, green: 0.11, blue: 0.17)],
                                     startPoint: .top, endPoint: .bottom))
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(LinearGradient(colors: [Color.black.opacity(0.9), FoilInk.bone.opacity(0.5)],
                                             startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
            // The receiving lip itself: the lower rim, lit along its edge.
            Rectangle().fill(FoilInk.bone.opacity(0.55)).frame(height: 1).padding(.horizontal, 6)
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 5)
        }
        .accessibilityHidden(true)
    }
}


/// What the crease must respect on one layer, measured where it is drawn, in that layer's own
/// untilted, unlifted space: the lettering and controls it passes by, and the apertures it crosses
/// rim to rim. The layer draws its own stretch of the crease from these, so the crease (like its
/// notch) tilts and lifts with the layer.
struct FoilCreaseMarks: PreferenceKey {
    struct Value: Equatable {
        var keepOut: [CGRect] = []
        var apertures: [CGRect] = []
    }
    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let n = nextValue()
        value.keepOut += n.keepOut
        value.apertures += n.apertures
    }
}

private struct FoilCreaseSpaceKey: EnvironmentKey { static let defaultValue = "contact" }

/// Gives a layer its own crease space: the marks on it are measured there, and its stretch of the
/// crease is drawn over it from them, before any tilt or lift is applied to the layer.
struct FoilLayerCrease<Crease: View>: ViewModifier {
    let space: String
    @ViewBuilder let crease: (FoilCreaseMarks.Value) -> Crease
    func body(content: Content) -> some View {
        content
            .environment(\.foilCreaseSpace, space)
            .coordinateSpace(name: space)
            .overlayPreferenceValue(FoilCreaseMarks.self) { crease($0) }
    }
}

extension EnvironmentValues {
    /// The coordinate space crease marks are measured in: the layer they are drawn on.
    var foilCreaseSpace: String {
        get { self[FoilCreaseSpaceKey.self] }
        set { self[FoilCreaseSpaceKey.self] = newValue }
    }
}

private struct FoilCreaseMark: ViewModifier {
    let pad: CGFloat
    let aperture: Bool
    @Environment(\.foilCreaseSpace) private var space
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            let r = g.frame(in: .named(space)).insetBy(dx: -pad, dy: -pad)
            Color.clear.preference(key: FoilCreaseMarks.self,
                                   value: aperture ? .init(apertures: [r]) : .init(keepOut: [r]))
        })
    }
}

/// The phrase being typed, as crease keep-out: the field reports only where its text (or its
/// placeholder) and caret are written, measured as typed, not the whole field.
struct FoilCreasePhrase: ViewModifier {
    let text: String
    let font: CGFloat
    let inset: CGFloat
    @Environment(\.foilCreaseSpace) private var space
    func body(content: Content) -> some View {
        content.background(GeometryReader { g in
            let o = g.frame(in: .named(space)).origin
            Color.clear.preference(key: FoilCreaseMarks.self, value: .init(keepOut: [
                FoilCreasePhrase.ink(text, font: font, inset: inset, size: g.size).offsetBy(dx: o.x, dy: o.y).insetBy(dx: -3, dy: -3)]))
        })
    }

    /// Where a leading-aligned field writes `text` (the placeholder when empty) and its caret.
    static func ink(_ text: String, font: CGFloat, inset: CGFloat, size s: CGSize) -> CGRect {
        let f = UIFont.systemFont(ofSize: font, weight: .medium)
        let shown = text.isEmpty ? "Phrase" : text
        let w = (shown as NSString).size(withAttributes: [.font: f]).width + 3
        let h = f.lineHeight
        return CGRect(x: inset, y: (s.height - h) / 2, width: min(w, max(s.width - inset * 2, 0)), height: h)
    }
}

/// A sample's drawn lettering (Canvas glyphs no view reports), as crease keep-out.
struct FoilCreaseInk: ViewModifier {
    let step: MissionStep
    let enabled: Bool
    @Environment(\.foilCreaseSpace) private var space
    func body(content: Content) -> some View {
        if enabled {
            content.background(GeometryReader { g in
                let o = g.frame(in: .named(space)).origin
                Color.clear.preference(key: FoilCreaseMarks.self, value: .init(keepOut: FoilSample.inkRects(step, size: g.size)
                    .map { $0.offsetBy(dx: o.x, dy: o.y).insetBy(dx: -3, dy: -3) }))
            })
        } else {
            content
        }
    }
}

extension View {
    /// Reports this view's bounds (padded) as lettering the crease passes by.
    func creaseKeepOut(_ pad: CGFloat = 3) -> some View {
        modifier(FoilCreaseMark(pad: pad, aperture: false))
    }

    /// Reports this view's bounds as an aperture the crease crosses rim to rim.
    func creaseAperture() -> some View {
        modifier(FoilCreaseMark(pad: 0, aperture: true))
    }
}
