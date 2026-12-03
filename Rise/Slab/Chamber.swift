import SwiftUI

/// Inside the stone: what you see when the slab splits open around a cut. The
/// alarm's own sky lights it from above; everything here is a physical part of
/// the cut — the time you drag, the day bolts, the mission crossbars, the
/// backup fractures, the check wire.
struct Chamber: View {
    @State var config: AlarmConfig
    let sky: SIMD3<Double>
    let onClose: (AlarmConfig?) -> Void
    let onAdvanced: (AlarmConfig) -> Void
    let onPreview: (AlarmConfig) -> Void
    let onDelete: () -> Void

    @State private var picking = false
    @State private var scrubAccum: CGFloat = 0
    @State private var scrubLast: CGFloat = 0
    @State private var deleteHold = false

    private var light: Color { Color(red: sky.x, green: sky.y, blue: sky.z) }
    /// The sky, at a darkroom-safe brightness, for text and lit parts.
    private var lit: Color {
        let l = sky * (0.55 / max(0.3, (sky.x + sky.y + sky.z) / 3)) + 0.25
        return Color(red: min(l.x, 1), green: min(l.y, 1), blue: min(l.z, 1))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                timeRow
                label
                bolts
                crossbars
                fractures
                checkWire
                controls
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 22)
        }
        .scrollIndicators(.hidden)
        .background {
            ZStack {
                Color(white: 0.03)
                LinearGradient(colors: [light.opacity(0.42), light.opacity(0.08), .clear], startPoint: .top, endPoint: .center)
                LinearGradient(colors: [.clear, light.opacity(0.18)], startPoint: .center, endPoint: .bottom)
            }
        }
        .overlay(alignment: .top) { Rectangle().fill(.black.opacity(0.85)).frame(height: 10).blur(radius: 6).offset(y: -4) }
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.12)).frame(height: 0.75) }
        .sensoryFeedback(.selection, trigger: config.weekdays)
        .sensoryFeedback(.impact(weight: .light, intensity: 0.5), trigger: config.minute)
        .sensoryFeedback(.impact(weight: .medium), trigger: config.missions)
        .sensoryFeedback(.selection, trigger: config.backupCount)
        .sensoryFeedback(.selection, trigger: config.wakeCheckMinutes)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: config)
    }

    private func engraved(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .tracking(1.4)
            .foregroundStyle(Color(white: 0.48))
    }

    // MARK: Time

    /// Drag the numerals up or down: slow for minutes, fast for fives.
    private var timeRow: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                engraved("Drag the time ↕")
                Text(config.timeText)
                    .font(.system(size: 64, weight: .semibold).monospacedDigit())
                    .tracking(-2)
                    .foregroundStyle(lit)
                    .contentTransition(.numericText())
                    .gesture(scrub)
                    .accessibilityLabel("Time \(config.timeText)")
                    .accessibilityAdjustableAction { d in shift(d == .increment ? 1 : -1) }
            }
            Spacer()
            Button { onClose(config) } label: {
                Text("Seal in")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(lit, in: .capsule)
            }
            .buttonStyle(.plain)
        }
    }

    private var scrub: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { v in
                let fast = abs(v.velocity.height) > 280
                let per: CGFloat = fast ? 6 : 5
                scrubAccum += v.translation.height - scrubLast
                scrubLast = v.translation.height
                while abs(scrubAccum) >= per {
                    let s = scrubAccum > 0 ? 1 : -1
                    shift(fast ? 5 * s : s)
                    scrubAccum -= per * CGFloat(s)
                }
            }
            .onEnded { _ in scrubAccum = 0; scrubLast = 0 }
    }

    private func shift(_ minutes: Int) {
        let m = ((config.hour * 60 + config.minute + minutes) % 1440 + 1440) % 1440
        config.hour = m / 60
        config.minute = m % 60
    }

    private var label: some View {
        TextField("", text: $config.label, prompt: Text("Name this cut").foregroundStyle(Color(white: 0.35)))
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(Color(white: 0.85))
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .background(Color(white: 0.07), in: .rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.06), lineWidth: 1))
            .submitLabel(.done)
    }

    // MARK: Days

    /// Seven bolts through the stone: lit days ring.
    private var bolts: some View {
        VStack(alignment: .leading, spacing: 10) {
            engraved(config.weekdays.isEmpty ? "Days · none: rings once" : "Days · \(config.repeatText)")
            HStack(spacing: 0) {
                ForEach(Weekday.mondayFirst) { day in
                    let on = config.weekdays.contains(day)
                    Button {
                        if on { config.weekdays.remove(day) } else { config.weekdays.insert(day) }
                    } label: {
                        Text(day.shortSymbol)
                            .font(.system(size: 15, weight: .bold, design: .monospaced))
                            .foregroundStyle(on ? .black : Color(white: 0.45))
                            .frame(width: 40, height: 40)
                            .background {
                                if on {
                                    Circle().fill(lit).shadow(color: lit.opacity(0.6), radius: 8)
                                } else {
                                    Circle().fill(Color(white: 0.02))
                                        .overlay(Circle().strokeBorder(LinearGradient(colors: [.black, .white.opacity(0.14)], startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(day.fullName)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Missions

    /// The crossbars clamping the cut: tap one to thicken it (difficulty), hold for more.
    private var crossbars: some View {
        VStack(alignment: .leading, spacing: 10) {
            engraved("Crossbars · solved in order")
            HStack(alignment: .top, spacing: 10) {
                ForEach(Array(config.missions.enumerated()), id: \.offset) { index, step in
                    bar(index: index, step: step)
                }
                if config.missions.count < AlarmConfig.maxMissions {
                    Button { withAnimation(.snappy) { picking.toggle() } } label: {
                        VStack(spacing: 6) {
                            Image(systemName: picking ? "xmark" : "plus")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color(white: 0.55))
                                .frame(width: 54, height: 72)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color(white: 0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 4])))
                            Text(picking ? "Close" : "Bolt one")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color(white: 0.5))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(picking ? "Close mission list" : "Add a mission")
                }
            }
            if picking { picker }
        }
    }

    private func bar(index: Int, step: MissionStep) -> some View {
        let width: CGFloat = step.kind.hasDifficulty ? [Difficulty.easy: 40, .normal: 54, .hard: 68][step.difficulty] ?? 54 : 40
        return VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.09), lineWidth: 1))
                    .shadow(color: .black.opacity(0.8), radius: 6, x: 3, y: 5)
                Image(systemName: step.kind.systemImage)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(lit)
            }
            .frame(width: width, height: 72)
            .frame(minWidth: 54)
            Text(step.kind.chipTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color(white: 0.8))
            Text(step.kind.hasDifficulty ? step.difficulty.title : step.detail)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Color(white: 0.45))
        }
        .contentShape(.rect)
        .onTapGesture {
            guard step.kind.hasDifficulty, config.missions.indices.contains(index) else { return }
            let all = Difficulty.allCases
            let i = all.firstIndex(of: step.difficulty) ?? 0
            config.missions[index].difficulty = all[(i + 1) % all.count]
        }
        .contextMenu {
            if index > 0 { Button("Do earlier", systemImage: "arrow.left") { config.missions.swapAt(index, index - 1) } }
            if index < config.missions.count - 1 { Button("Do later", systemImage: "arrow.right") { config.missions.swapAt(index, index + 1) } }
            if config.missions.count > 1 {
                Button("Remove", systemImage: "minus.circle", role: .destructive) { _ = config.missions.remove(at: index) }
            }
        }
        .accessibilityLabel("Mission \(index + 1): \(step.kind.chipTitle), \(step.difficulty.title)")
        .accessibilityHint("Tap to change difficulty")
    }

    private var picker: some View {
        let kinds: [MissionKind] = [.math, .memory, .order, .typing, .shake, .walk, .photo, .scan, .none]
        return ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(kinds, id: \.self) { kind in
                    let taken = config.missions.contains { $0.kind == kind }
                    Button {
                        add(kind)
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: kind.systemImage)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(taken ? Color(white: 0.3) : Color(white: 0.85))
                                .frame(width: 54, height: 54)
                                .background(Color(white: 0.08), in: .rect(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                            Text(kind.chipTitle)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color(white: taken ? 0.3 : 0.7))
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(taken)
                }
            }
        }
        .scrollIndicators(.hidden)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func add(_ kind: MissionKind) {
        picking = false
        config.missions.append(MissionStep(kind: kind))
        if kind == .walk { WalkMissionView.requestAccess() }
        // A code or a photo needs setting up with the camera: the full editor does that.
        if (kind == .scan && config.scanPayload == nil) || (kind == .photo && config.photoID == nil) {
            onAdvanced(config)
        }
    }

    // MARK: Backups

    /// The fractures under the cut: drag along them to set how many; past the end
    /// they run on until you're done.
    private var fractures: some View {
        VStack(alignment: .leading, spacing: 10) {
            engraved(config.backupsUntilDone ? "Backups · until done" : config.backupCount == 0 ? "Backups · none" : "Backups · \(config.backupCount)")
            GeometryReader { geo in
                Canvas { ctx, size in
                    let spacing: CGFloat = [1: 6, 2: 9, 3: 12, 4: 13, 5: 15][config.backupIntervalMinutes] ?? 15
                    let count = config.backupsUntilDone ? Int(size.width / spacing) : config.backupCount
                    ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: 6), cornerRadius: 3), with: .color(Color(white: 0.06)))
                    for i in 0..<count {
                        let x = 4 + CGFloat(i) * spacing
                        guard x < size.width - 2 else { break }
                        let fade = config.backupsUntilDone ? max(0.15, 1 - Double(x / size.width)) : 1
                        let len: CGFloat = config.backupsUntilDone ? 20 + CGFloat((i * 7) % 5) * 3 : 16
                        ctx.fill(Path(CGRect(x: x - 0.8, y: 3, width: 1.6, height: len)), with: .color(lit.opacity(fade)))
                    }
                }
                .contentShape(.rect)
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let f = v.location.x / max(geo.size.width, 1)
                    if f > 0.93 {
                        config.backupsUntilDone = true
                    } else {
                        config.backupsUntilDone = false
                        config.backupCount = min(max(Int((f / 0.93 * 20).rounded()), 0), 20)
                    }
                })
            }
            .frame(height: 34)
            HStack(spacing: 8) {
                engraved("Every")
                ForEach([1, 2, 3, 5], id: \.self) { m in
                    let on = config.backupIntervalMinutes == m
                    Button { config.backupIntervalMinutes = m } label: {
                        Text("\(m) min")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(on ? .black : Color(white: 0.6))
                            .padding(.horizontal, 10)
                            .frame(minHeight: 34)
                            .background(on ? lit : Color(white: 0.07), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Wake-up check

    private var checkWire: some View {
        VStack(alignment: .leading, spacing: 10) {
            engraved(config.wakeCheckMinutes == 0 ? "Wake-up check · off" : "Wake-up check · \(config.wakeCheckMinutes) min after")
            HStack(spacing: 0) {
                ForEach(AlarmConfig.wakeCheckChoices, id: \.self) { m in
                    let on = config.wakeCheckMinutes == m
                    Button { config.wakeCheckMinutes = m } label: {
                        VStack(spacing: 6) {
                            Capsule()
                                .fill(on ? lit : Color(white: m == 0 ? 0.1 : 0.16))
                                .frame(height: on ? 4 : 2)
                                .shadow(color: on ? lit : .clear, radius: 6)
                            Text(m == 0 ? "Off" : "+\(m)")
                                .font(.system(size: 12, weight: on ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(on ? lit : Color(white: 0.45))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Seal, try, more

    private var controls: some View {
        HStack(spacing: 10) {
            chip(config.enabled ? "Seal shut" : "Reopen", systemImage: config.enabled ? "lock" : "lock.open") {
                config.enabled.toggle()
            }
            chip("Try it", systemImage: "play") { onPreview(config) }
            chip("More", systemImage: "slider.horizontal.3") { onAdvanced(config) }
            Spacer(minLength: 0)
            Button { deleteHold = true } label: {
                Image(systemName: "trash")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 1, green: 0.45, blue: 0.42))
                    .frame(width: 44, height: 44)
                    .background(Color(red: 0.35, green: 0.06, blue: 0.06).opacity(0.55), in: .circle)
                    .overlay(Circle().strokeBorder(Color(red: 1, green: 0.45, blue: 0.42).opacity(0.3), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete alarm")
            .confirmationDialog("Delete \(config.timeText) \(config.displayLabel)?", isPresented: $deleteHold, titleVisibility: .visible) {
                Button("Delete alarm", role: .destructive, action: onDelete)
            } message: {
                Text("The cut is filled in and its backups are cancelled.")
            }
        }
    }

    private func chip(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(white: 0.8))
                .padding(.horizontal, 12)
                .frame(minHeight: 38)
                .background(Color(white: 0.08), in: .capsule)
                .overlay(Capsule().strokeBorder(.white.opacity(0.07), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
