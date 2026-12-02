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
        VStack(spacing: 14) {
            // Overhead shutter.
            ZStack {
                Capsule().fill(CausticPalette.iron).frame(height: 8)
                Capsule().fill(CausticPalette.candle.opacity(shutterOpen ? 0.8 : 0)).frame(width: shutterOpen ? 220 : 0, height: 2)
                    .shadow(color: CausticPalette.candle, radius: 4)
            }
            .frame(width: 240)
            .animation(.easeInOut(duration: 0.3), value: shutterOpen)
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                let gap = 7.0
                let cell = (side - gap * Double(m.side - 1)) / Double(m.side)
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(width: side, height: side)
                    ForEach(0..<(m.side * m.side), id: \.self) { i in
                        tile(i, cell: cell)
                            .frame(width: cell, height: cell)
                            .offset(x: Double(i % m.side) * (cell + gap), y: Double(i / m.side) * (cell + gap))
                    }
                    // Golden laser zigzag across every raised mirror and out the exit.
                    if laser > 0 {
                        Path { p in
                            let pts = picked.map { i in CGPoint(x: Double(i % m.side) * (cell + gap) + cell / 2, y: Double(i / m.side) * (cell + gap) + cell / 2) }
                            guard let first = pts.first else { return }
                            p.move(to: CGPoint(x: -30, y: first.y))
                            for q in pts { p.addLine(to: q) }
                            p.addLine(to: CGPoint(x: side + 40, y: pts.last!.y))
                        }
                        .trim(from: 0, to: laser)
                        .stroke(CausticPalette.gold, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .shadow(color: CausticPalette.candle, radius: 6)
                    }
                }
                .frame(width: side, height: side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .aspectRatio(1, contentMode: .fit)
            .padding(.horizontal, 30)
            Text(showing ? "WATCH" : m.rounds > 1 ? "ROUND \(min(round + 1, m.rounds)) OF \(m.rounds) · \(picked.count) / \(m.tiles)" : "\(picked.count) / \(m.tiles)")
                .font(CausticType.readout(10))
                .projectedLight(CausticPalette.ivory.opacity(0.75), bloom: 2)
        }
        .task(id: "\(fresh)-\(replay)") { await reveal(newPattern: replay == 0) }
    }

    private func tile(_ i: Int, cell: Double) -> some View {
        let up = (showing && lit.contains(i)) || picked.contains(i)
        let isWrong = wrong == i
        return ZStack {
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(colors: [Color(hex: 0x15161A), Color(hex: 0x050506)], startPoint: .topLeading, endPoint: .bottomTrailing))
            RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
            if up {
                RoundedRectangle(cornerRadius: 3).fill(CausticPalette.candle.opacity(picked.contains(i) ? 0.85 : 0.7))
                    .shadow(color: CausticPalette.candle, radius: 8)
            }
            if isWrong { RoundedRectangle(cornerRadius: 3).fill(CausticPalette.ember.opacity(0.45)) }
        }
        .rotation3DEffect(.degrees(up ? 0 : 58), axis: (x: 1, y: 0, z: 0), anchor: .bottom, perspective: 0.5)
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
