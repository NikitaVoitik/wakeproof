import SwiftUI

/// Memory — The Caustic Mirror Lattice (§5.3). Beveled obsidian mirror tiles
/// flush in the floor. An overhead shutter opens; target mirrors tilt upright
/// to catch hidden amber light (soft micro-ticks), then flatten dark. Tap the
/// remembered tiles; a wrong tile flashes dim vermilion and the pattern
/// replays. The last tile sends a golden laser zigzag across every raised mirror.
struct CausticMirrorLattice: View {
    let spec: CausticSpec
    let onComplete: () -> Void

    @State private var lit: [Int] = []
    @State private var picked: [Int] = []
    @State private var showing = true
    @State private var shutterOpen = false
    @State private var round = 0
    @State private var wrong: Int?
    @State private var replay = 0
    @State private var laser = 0.0
    @State private var fresh = 0

    private var m: (side: Int, tiles: Int, rounds: Int, show: Double) { spec.memory }

    var body: some View {
        VStack(spacing: 0) {
            CausticSlitShutter(open: shutterOpen)
                .frame(width: 252, height: 34)
                .zIndex(1)
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let gap = 8.0
                let cell = (side - gap * Double(m.side - 1)) / Double(m.side)
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: side, height: side)
                    // Caustics each raised mirror casts across the well floor.
                    ZStack(alignment: .topLeading) {
                    ForEach(0..<(m.side * m.side), id: \.self) { i in
                        let up = (showing && lit.contains(i)) || picked.contains(i)
                        CausticCausticPool(intensity: 1.4, scale: cell * 0.7, seed: Double(i) * 1.7 + 5)
                            .frame(width: cell * 1.9, height: cell * 1.9)
                            .mask(RadialGradient(colors: [.white, .white.opacity(0.5), .clear], center: .center, startRadius: cell * 0.2, endRadius: cell * 0.95))
                            .blendMode(.plusLighter)
                            .offset(x: Double(i % m.side) * (cell + gap) - cell * 0.35, y: Double(i / m.side) * (cell + gap) - cell * 0.2)
                            .opacity(up ? 0.75 : 0)
                            .animation(.easeInOut(duration: 0.3), value: up)
                    }
                    }
                    .frame(width: side, height: side, alignment: .topLeading)
                    .clipShape(Rectangle().inset(by: -5))
                    .allowsHitTesting(false)
                    ForEach(0..<(m.side * m.side), id: \.self) { i in
                        tile(i, cell: cell)
                            .frame(width: cell, height: cell)
                            .offset(x: Double(i % m.side) * (cell + gap), y: Double(i / m.side) * (cell + gap))
                    }
                    // Golden laser zigzag across every raised mirror and out the exit.
                    if laser > 0 {
                        let beam = Path { p in
                            let pts = picked.map { i in CGPoint(x: Double(i % m.side) * (cell + gap) + cell / 2, y: Double(i / m.side) * (cell + gap) + cell / 2) }
                            guard let first = pts.first else { return }
                            p.move(to: CGPoint(x: -44, y: first.y))
                            for q in pts { p.addLine(to: q) }
                            p.addLine(to: CGPoint(x: side + 44, y: pts.last!.y))
                        }
                        beam.trim(from: 0, to: laser)
                            .stroke(CausticPalette.candle.opacity(0.55), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                            .blur(radius: 5)
                        beam.trim(from: 0, to: laser)
                            .stroke(CausticPalette.gold, style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
            // The carved stone well the mirrors sit flush in.
            .padding(14)
            .background(CausticPart(shape: 6, bevel: 9, recessed: true, base: CausticSurfaceMaterial.wellStone, grain: 0.8, seed: 31, shadow: 10))
            .padding(10)
            .background(CausticPart(shape: 12, bevel: 7, base: CausticSurfaceMaterial.basalt, grain: 0.7, seed: 32, specular: 0.6))
            .shadow(color: .black.opacity(0.7), radius: 12, y: 8)
            // The fan of light the open slit throws down into the well.
            .overlay(alignment: .top) {
                CausticLightFan(top: 200)
                    .fill(LinearGradient(colors: [CausticPalette.candle.opacity(0.22), CausticPalette.candle.opacity(0.06), .clear],
                                         startPoint: .top, endPoint: .bottom))
                    .blendMode(.plusLighter)
                    .opacity(shutterOpen ? 1 : 0)
                    .animation(.easeInOut(duration: 0.35), value: shutterOpen)
                    .allowsHitTesting(false)
            }
            .padding(.horizontal, 26)
            .padding(.top, -6)
            Text(showing ? "WATCH" : m.rounds > 1 ? "ROUND \(min(round + 1, m.rounds)) OF \(m.rounds) · \(picked.count) / \(m.tiles)" : "\(picked.count) / \(m.tiles)")
                .font(CausticType.readout(11, weight: .semibold))
                .monospacedDigit()
                .projectedLight(CausticPalette.ivory.opacity(0.75), bloom: 2)
                .padding(.top, 16)
        }
        .task(id: "\(fresh)-\(replay)") { await reveal(newPattern: replay == 0) }
    }

    private func tile(_ i: Int, cell: Double) -> some View {
        let up = (showing && lit.contains(i)) || picked.contains(i)
        let isWrong = wrong == i
        return ZStack {
            // The socket in the well floor.
            CausticPart(shape: 3, bevel: 3, recessed: true, base: Color(hex: 0x121110), seed: Double(i) + 40, shadow: 4)
            // Light the raised mirror throws back onto the stone.
            CausticCausticPool(intensity: 1.3, scale: cell * 0.42, seed: Double(i) * 1.3 + 2)
                .blendMode(.plusLighter)
                .opacity(up ? 0.9 : 0)
            // The beveled obsidian mirror.
            ZStack {
                CausticPart(shape: 3, bevel: 6, surface: .glass, base: CausticSurfaceMaterial.obsidian,
                            tint: up ? CausticPalette.candle : CausticSurfaceMaterial.glassSheen,
                            seed: Double(i), emission: up ? (picked.contains(i) ? 0.22 : 0.16) : 0, specular: up ? 1.8 : 0.9)
                // Polished face catching the slit: a metallic amber sweep.
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(stops: [.init(color: .clear, location: 0.15),
                                                 .init(color: CausticSurfaceMaterial.moltenGold.opacity(0.55), location: 0.42),
                                                 .init(color: CausticPalette.candle.opacity(0.25), location: 0.55),
                                                 .init(color: .clear, location: 0.85)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .padding(5)
                    .blendMode(.plusLighter)
                    .opacity(up ? 1 : 0)
                if isWrong {
                    RoundedRectangle(cornerRadius: 3).fill(CausticPalette.ember.opacity(0.5)).padding(2).blendMode(.plusLighter)
                }
            }
            .shadow(color: .black.opacity(up ? 0.8 : 0.3), radius: up ? 5 : 1, y: up ? 6 : 1)
            .rotation3DEffect(.degrees(up ? 0 : 58), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
            .shadow(color: CausticPalette.candle.opacity(up ? 0.45 : 0), radius: 8)
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.9), value: up)
        .contentShape(Rectangle())
        .onTapGesture { tap(i) }
        .accessibilityLabel("Mirror row \(i / m.side + 1), column \(i % m.side + 1)")
        .accessibilityValue(up ? "raised" : "")
        .accessibilityAddTraits(.isButton)
    }

    private func reveal(newPattern: Bool) async {
        if newPattern || lit.isEmpty {
            var all = Array(0..<(m.side * m.side)); all.shuffle()
            lit = Array(all.prefix(m.tiles))
        }
        picked = []
        wrong = nil
        showing = true
        shutterOpen = true
        // Soft rhythmic micro-ticks while the mirrors catch the light.
        let ticks = Int(m.show / 0.25)
        for _ in 0..<ticks {
            CausticHaptics.shared.microTick()
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled { return }
        }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "RiseHoldSolved") { return }   // design eval: keep the pattern up
        #endif
        shutterOpen = false
        showing = false
    }

    private func tap(_ i: Int) {
        guard !showing, laser == 0, !picked.contains(i) else { return }
        guard lit.contains(i) else {
            // Dull thud, dim vermilion, then the same pattern replays cleanly.
            CausticHaptics.shared.dullThud()
            wrong = i
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                replay += 1
            }
            return
        }
        CausticHaptics.shared.glassLatch()
        picked.append(i)
        if Set(picked) == Set(lit) {
            round += 1
            if round >= m.rounds {
                CausticHaptics.shared.crystalSwell()
                withAnimation(.easeInOut(duration: 0.8)) { laser = 1 }
                Task { try? await Task.sleep(for: .milliseconds(950)); onComplete() }
            } else {
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    replay = 0
                    fresh += 1
                }
            }
        }
    }
}

/// The overhead mechanical slit aperture: two cast-iron jaws on a machined
/// brass rail part to reveal a hot slit of dawn light.
struct CausticSlitShutter: View {
    let open: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let slotW = w - 40
            ZStack {
                CausticPart(shape: 6, bevel: 4, surface: .brushed, base: CausticSurfaceMaterial.brassBody, grain: 0.7, seed: 61, specular: 1.1)
                // Mounting screws.
                ForEach([-1.0, 1.0], id: \.self) { side in
                    CausticPart(kind: .disc, bevel: 3, surface: .brass, base: CausticSurfaceMaterial.brassDark, seed: 62 + side, specular: 1.3)
                        .frame(width: 9, height: 9)
                        .overlay(Rectangle().fill(.black.opacity(0.75)).frame(width: 7, height: 1.2).rotationEffect(.degrees(35 * side)))
                        .offset(x: side * (w / 2 - 11))
                }
                // The recessed slot the jaws run in.
                ZStack {
                    CausticPart(shape: 2, bevel: 3, recessed: true, base: Color(hex: 0x0E0D0C), seed: 63, shadow: 3)
                    // The slit of light between the jaws.
                    Rectangle()
                        .fill(LinearGradient(colors: [CausticPalette.candle, CausticSurfaceMaterial.moltenGold, CausticPalette.candle], startPoint: .leading, endPoint: .trailing))
                        .frame(height: 3)
                        .shadow(color: CausticPalette.candle, radius: 4)
                        .opacity(open ? 1 : 0)
                    // Two cast-iron jaws with beveled lips.
                    HStack(spacing: 0) {
                        CausticPart(shape: 1.5, bevel: 4, surface: .iron, base: CausticSurfaceMaterial.castIron, tint: CausticSurfaceMaterial.ironSpec, seed: 64, specular: 1.4)
                            .frame(width: slotW / 2)
                            .overlay(alignment: .trailing) {
                                Rectangle().fill(CausticPalette.candle.opacity(open ? 0.85 : 0)).frame(width: 1.2).padding(.vertical, 3)
                            }
                            .offset(x: open ? -slotW * 0.44 : 0)
                        CausticPart(shape: 1.5, bevel: 4, surface: .iron, base: CausticSurfaceMaterial.castIron, tint: CausticSurfaceMaterial.ironSpec, seed: 65, specular: 1.4)
                            .frame(width: slotW / 2)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(CausticPalette.candle.opacity(open ? 0.85 : 0)).frame(width: 1.2).padding(.vertical, 3)
                            }
                            .offset(x: open ? slotW * 0.44 : 0)
                    }
                    .padding(2)
                }
                .frame(width: slotW, height: h - 14)
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }
            .animation(.easeInOut(duration: 0.32), value: open)
        }
        .shadow(color: .black.opacity(0.7), radius: 6, y: 4)
        .accessibilityHidden(true)
    }
}

/// A trapezoid fan widening from the slit (`top` wide) to the full width below.
struct CausticLightFan: Shape {
    var top: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX - top / 2, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX + top / 2, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}
