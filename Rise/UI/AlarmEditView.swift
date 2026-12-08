import SwiftUI

/// The editor starts with the alarm's own glass, re-cut live: the light warms
/// with the time, the ribs re-space with the backup cadence.
struct AlarmEditView: View {
    @State var config: AlarmConfig
    let isNew: Bool

    @Environment(AlarmStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    /// The alarm locked while this sheet was open (it's within an hour of ringing).
    @State private var lockedWhileEditing = false
    @State private var registeringCode = false
    @State private var takingPhoto = false
    @State private var savingPhoto = false
    @State private var addingMission = DebugScene.is("editor-add")
    @State private var customDays = false
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 84
    @ScaledMetric(relativeTo: .title3) private var iconColumn: CGFloat = 28

    private let editSpring = Animation.spring(response: 0.24, dampingFraction: 0.9)
    private var needsCode: Bool { (config.usesScan && config.scanPayload == nil) || (config.usesPhoto && config.photoID == nil) }

    init(config: AlarmConfig, isNew: Bool) {
        _config = State(initialValue: config)
        self.isNew = isNew
    }

    private var time: Binding<Date> {
        Binding {
            Calendar.current.date(bySettingHour: config.hour, minute: config.minute, second: 0, of: .now) ?? .now
        } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            config.hour = parts.hour ?? 7
            config.minute = parts.minute ?? 0
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    previewCard
                    card { repeatSection }
                    card { missionSection }
                    card { backupSection }

                    if !isNew {
                        Button(role: .destructive) {
                            guard store.delete(id: config.id) else { lockedWhileEditing = true; return }
                            Task { await AlarmScheduler.sync() }
                            dismiss()
                        } label: {
                            Label("Delete alarm", systemImage: "trash")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.glass)
                        .tint(Palette.error)
                    }
                }
                .padding(16)
                .animation(editSpring, value: config)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .background(Palette.desk.ignoresSafeArea())
            .navigationTitle(isNew ? "New alarm" : "Edit alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(needsCode ? Palette.pencil : Palette.onSignal)
                    }
                        .buttonStyle(.glassProminent)
                        .tint(Palette.signal)
                        .accessibilityLabel("Save alarm")
                        .disabled(needsCode)
                        .accessibilityHint(needsCode ? "Register a code or photo, or remove that mission first" : "")
                }
            }
            .sheet(isPresented: $registeringCode) { registerSheet }
            .alert("This alarm is locked", isPresented: $lockedWhileEditing) {
                Button("Close without saving", role: .cancel) { dismiss() }
            } message: {
                Text("It rings within the hour, so it can't be changed or deleted until you're up.")
            }
            .fullScreenCover(isPresented: $takingPhoto) {
                DarkroomCamera(title: "Your spot", hint: "Somewhere you have to get up for: the sink, the kettle, the front door.") { image in
                    takingPhoto = false
                    guard let image else { return }
                    savingPhoto = true
                    Task {
                        if let id = await PhotoStore.save(image) {
                            if let old = config.photoID { PhotoStore.delete(old) }
                            config.photoID = id
                            if !config.usesPhoto, config.missions.count < AlarmConfig.maxMissions {
                                withAnimation(editSpring) { config.missions.append(MissionStep(kind: .photo)) }
                            }
                        }
                        savingPhoto = false
                    }
                }
            }
        }
    }

    // MARK: Cards

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Slab(corner: 20, padding: 16, content: content)
    }

    /// The glass as it will look on Home, then time and label.
    /// The band as it will look once saved (always lit, even while it's off).
    private var draftBand: ReedBand {
        var draft = config
        draft.enabled = true
        return draft.band(dark: scheme == .dark)
    }

    private var previewCard: some View {
        VStack(spacing: 0) {
            draftBand
                .frame(height: 64)
                .overlay(alignment: .trailing) {
                    if config.wakeCheckMinutes > 0 {
                        // The wake-up check: a detached echo rib at the far edge.
                        Capsule()
                            .fill(LinearGradient(colors: [Palette.ok, .white.opacity(0.9), Palette.ok], startPoint: .top, endPoint: .bottom))
                            .frame(width: 4)
                            .padding(.vertical, 12)
                            .padding(.trailing, 14)
                            .transition(.opacity)
                    }
                }
            VStack(alignment: .leading, spacing: 14) {
                summaryLine
                timeSection
                labelField
            }
            .padding(16)
        }
        .background(Palette.paper)
        .clipShape(.rect(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Palette.rule, lineWidth: 1))
    }

    /// "Rings tomorrow · in 12 h 23 min · backups every minute until done"
    private var summaryLine: some View {
        var parts: [String] = []
        if let next = nextRing {
            let day = dayStamp(next)
            parts.append("Rings \(["Today", "Tomorrow"].contains(day) ? day.lowercased() : day) \(untilText(next))")
        }
        parts.append(config.stripSpec.prefix(1).lowercased() + config.stripSpec.dropFirst())
        if config.wakeCheckMinutes > 0 { parts.append("check +\(config.wakeCheckMinutes) min") }
        return Text(parts.joined(separator: " · "))
            .font(.footnote.weight(.medium).monospacedDigit())
            .foregroundStyle(Palette.signalText)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.numericText())
    }

    // MARK: Time

    private var nextRing: Date? {
        var draft = config
        draft.enabled = true
        if !draft.repeats { draft.oneShotDate = WakePlanner.nextDate(hour: draft.hour, minute: draft.minute, after: .now) }
        return WakePlanner.nextOccurrence(of: draft, after: .now)
    }

    /// The wheel is always there: changing the time is the most common edit.
    private var timeSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Stamp("Time")
            if typeSize.isAccessibilitySize {
                Text(config.timeText)
                    .font(.clock(min(timeSize, 104)))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            if let clash = sameTimeAlarm {
                Label("Rings together with “\(clash.displayLabel)”: two alarms at \(config.timeText)", systemImage: "exclamationmark.circle.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.warn)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Another enabled alarm that rings at this minute on an overlapping day.
    private var sameTimeAlarm: AlarmConfig? {
        store.configs.first { other in
            guard other.id != config.id, other.enabled, other.hour == config.hour, other.minute == config.minute else { return false }
            if config.weekdays.isEmpty || other.weekdays.isEmpty { return true }
            return !config.weekdays.isDisjoint(with: other.weekdays)
        }
    }

    private var labelField: some View {
        HStack(spacing: 8) {
            Image(systemName: "pencil")
                .font(.subheadline)
                .foregroundStyle(Palette.pencil)
                .accessibilityHidden(true)
            TextField("Label", text: $config.label, prompt: Text(typeSize.isAccessibilitySize ? "Label" : "Label (optional)").foregroundStyle(Palette.pencil.opacity(0.7)), axis: .vertical)
                .font(.headline)
                .foregroundStyle(Palette.ink)
                .submitLabel(.done)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .background(Palette.raised, in: .rect(cornerRadius: 12))
    }

    private enum RepeatChoice: String, CaseIterable, Identifiable {
        case once = "Once", daily = "Every day", weekdays = "Weekdays", weekends = "Weekends", custom = "Custom"
        var id: String { rawValue }
        var days: Set<Weekday>? {
            switch self {
            case .once: []
            case .daily: Set(Weekday.allCases)
            case .weekdays: [.monday, .tuesday, .wednesday, .thursday, .friday]
            case .weekends: [.saturday, .sunday]
            case .custom: nil
            }
        }
    }

    private var repeatChoice: RepeatChoice {
        if customDays { return .custom }
        return RepeatChoice.allCases.first { $0.days == config.weekdays } ?? .custom
    }

    private var repeatSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout())
            header {
                Stamp("Repeat")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
                Picker("Repeat", selection: Binding(get: { repeatChoice }, set: { choice in
                    customDays = choice == .custom
                    if let days = choice.days { config.weekdays = days }
                })) {
                    ForEach(RepeatChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.menu)
                .tint(Palette.ink)
                .fixedSize()
            }
            .sensoryFeedback(.selection, trigger: config.weekdays)

            // Days are always one tap away; the menu above is for presets.
            HStack(spacing: 0) {
                ForEach(Weekday.mondayFirst) { day in dayCircle(day) }
            }
            if config.weekdays.isEmpty {
                Text("Rings once at the next \(config.timeText), then switches itself off.")
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func toggleDay(_ day: Weekday) {
        // The menu label follows the days (Weekdays, Every day…) as you tap.
        customDays = false
        if config.weekdays.contains(day) { config.weekdays.remove(day) } else { config.weekdays.insert(day) }
    }

    private func dayCircle(_ day: Weekday) -> some View {
        let on = config.weekdays.contains(day)
        return Button { toggleDay(day) } label: {
            Text(day.shortSymbol)
                .font(.subheadline.weight(.bold))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 42, height: 42)
                .foregroundStyle(on ? Palette.paper : Palette.ink)
                .background(on ? Palette.ink : .clear, in: .circle)
                .overlay(Circle().stroke(on ? .clear : Palette.faint, lineWidth: 1))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.weekdaySymbols[day.rawValue - 1])
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var missionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Stamp(config.missions.count > 1 ? "Missions, in order" : "Mission")
                Spacer()
                Text("\(config.missions.count) of \(AlarmConfig.maxMissions)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.pencil)
            }
            if let blocker = saveBlocker { blockerBanner(blocker) }

            VStack(spacing: 8) {
                ForEach(Array(config.missions.enumerated()), id: \.offset) { index, step in
                    missionRow(index: index, step: step)
                }
                if config.missions.count < AlarmConfig.maxMissions {
                    addRow
                }
            }
            .animation(editSpring, value: config.missions)
            .sensoryFeedback(.selection, trigger: config.missions)

            if config.usesScan { scanSlot }
            if config.usesPhoto { photoSlot }
            if savingPhoto {
                Label("Saving photo…", systemImage: "hourglass").font(.footnote).foregroundStyle(Palette.pencil)
            }
        }
        .sheet(isPresented: $addingMission) {
            AddMissionSheet(chosen: Set(config.missions.map(\.kind)), hasCode: config.scanPayload != nil,
                            hasPhoto: config.photoID != nil, onPick: add)
        }
    }

    /// Why Save is disabled, with the one action that fixes it.
    private func blockerBanner(_ text: String) -> some View {
        let fix: (String, () -> Void)? = {
            if config.usesScan, config.scanPayload == nil {
                return CodeScannerView.isAvailable ? ("Scan code", { registeringCode = true }) : ("Remove Scan", { remove(.scan) })
            }
            if config.usesPhoto, config.photoID == nil {
                return DarkroomCamera.isAvailable ? ("Take photo", { takingPhoto = true }) : ("Remove Photo", { remove(.photo) })
            }
            return nil
        }()
        return VStack(alignment: .leading, spacing: 10) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Palette.warn)
                .fixedSize(horizontal: false, vertical: true)
            if let fix {
                Button(fix.0, action: fix.1)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .background(Palette.raised, in: .capsule)
                    .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.warn.opacity(0.08), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.warn.opacity(0.5), lineWidth: 1))
    }

    private func remove(_ kind: MissionKind) {
        withAnimation(editSpring) { config.missions.removeAll { $0.kind == kind } }
    }

    /// One mission as a row: tap for difficulty, order and removal.
    private func missionRow(index: Int, step: MissionStep) -> some View {
        Menu {
            if step.kind.hasDifficulty {
                Picker("Difficulty", selection: Binding(
                    get: { config.missions.indices.contains(index) ? config.missions[index].difficulty : .normal },
                    set: { if config.missions.indices.contains(index) { config.missions[index].difficulty = $0 } }
                )) {
                    ForEach(Difficulty.allCases) { level in
                        Text("\(level.title) · \(MissionStep(kind: step.kind, difficulty: level).detail)").tag(level)
                    }
                }
            }
            if config.missions.count > 1 {
                Section {
                    if index > 0 {
                        Button("Do earlier", systemImage: "arrow.up") { move(from: index, to: index - 1) }
                    }
                    if index < config.missions.count - 1 {
                        Button("Do later", systemImage: "arrow.down") { move(from: index, to: index + 1) }
                    }
                    Button("Remove", systemImage: "minus.circle", role: .destructive) {
                        withAnimation(editSpring) { _ = config.missions.remove(at: index) }
                    }
                }
            }
        } label: {
            HStack(spacing: 12) {
                if !typeSize.isAccessibilitySize {
                    Text("\(index + 1)")
                        .font(.system(.footnote, design: .monospaced).weight(.bold))
                        .foregroundStyle(Palette.pencil)
                        .frame(width: 14)
                }
                Image(systemName: step.kind.systemImage)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Palette.signal)
                    .frame(width: iconColumn, height: iconColumn)
                VStack(alignment: .leading, spacing: 1) {
                    Text(typeSize.isAccessibilitySize ? "\(index + 1). \(step.kind.chipTitle)" : step.kind.chipTitle)
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                    Text(step.kind.hasDifficulty ? "\(step.difficulty.title) · \(step.detail)" : step.detail)
                        .font(.subheadline)
                        .foregroundStyle(Palette.pencil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Palette.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .background(Palette.raised, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Mission \(index + 1): \(step.kind.chipTitle), \(step.kind.hasDifficulty ? step.difficulty.title + ", " : "")\(step.detail)")
        .accessibilityHint("Change difficulty, order, or remove")
    }

    private var addRow: some View {
        Button { addingMission = true } label: {
            Label(config.missions.count == 1 ? "Add mission · chain one" : "Add mission", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Palette.pencil)
                .frame(maxWidth: .infinity, minHeight: 48)
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Palette.pencil.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4])))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a mission")
        .accessibilityHint("Up to \(AlarmConfig.maxMissions), done in order")
    }

    /// Why Save is disabled, if it is.
    private var saveBlocker: String? {
        if config.usesScan, config.scanPayload == nil {
            return CodeScannerView.isAvailable ? "Register a code for Scan to save." : "Scan needs a camera. Remove it to save."
        }
        if config.usesPhoto, config.photoID == nil {
            return DarkroomCamera.isAvailable ? "Take the reference photo to save." : "Photo needs a camera. Remove it to save."
        }
        return nil
    }

    private func move(from: Int, to: Int) {
        guard config.missions.indices.contains(from), config.missions.indices.contains(to) else { return }
        withAnimation(editSpring) { config.missions.swapAt(from, to) }
    }

    private func add(_ kind: MissionKind) {
        guard !config.missions.contains(where: { $0.kind == kind }), config.missions.count < AlarmConfig.maxMissions else { return }
        if kind == .scan, config.scanPayload == nil, CodeScannerView.isAvailable {
            // Nothing to scan yet: register first; it's added once a code is saved.
            registeringCode = true
        } else if kind == .photo, config.photoID == nil, DarkroomCamera.isAvailable {
            // Photograph the spot first; it's added once the photo is saved.
            takingPhoto = true
        } else {
            withAnimation(editSpring) { config.missions.append(MissionStep(kind: kind)) }
            // Ask for Motion & Fitness now, not half-asleep at the first Walk mission.
            if kind == .walk { WalkMissionView.requestAccess() }
        }
    }

    @ViewBuilder
    private var photoSlot: some View {
        if let id = config.photoID {
            HStack(spacing: 12) {
                if let image = PhotoStore.thumbnail(id) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 10))
                        .accessibilityLabel("Reference photo")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Photo saved").font(.footnote.weight(.medium)).foregroundStyle(Palette.ok)
                    Text("Put it somewhere you have to get up for: the sink, the kettle.")
                        .font(.caption)
                        .foregroundStyle(Palette.pencil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Retake") { takingPhoto = true }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(!DarkroomCamera.isAvailable)
            }
        }
    }

    @ViewBuilder
    private var scanSlot: some View {
        if let payload = config.scanPayload {
            HStack {
                Label("Code saved · ends in \(String(payload.suffix(4)))", systemImage: "checkmark.seal.fill")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Palette.ok)
                Spacer()
                Button("Replace") { registeringCode = true }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(!CodeScannerView.isAvailable)
            }
        } else if CodeScannerView.isAvailable {
            Button {
                registeringCode = true
            } label: {
                Label("Register a code", systemImage: "qrcode.viewfinder")
                    .font(.headline)
                    .foregroundStyle(Palette.onSignal)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Palette.signal, in: .rect(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Backups

    private var backupSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            header {
                Stamp("Backups")
                if !typeSize.isAccessibilitySize { Spacer() }
                if config.hasBackups {
                    Text(config.stripRange).font(.footnote.monospacedDigit()).foregroundStyle(Palette.pencil)
                }
            }

            draftBand
                .frame(height: 18)
                .clipShape(.rect(cornerRadius: 9))
                .accessibilityElement()
                .accessibilityLabel(config.stripAccessibility)

            Toggle(isOn: $config.backupsUntilDone.animation(editSpring)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Until I finish")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.ink)
                    Text("No last backup")
                        .font(.caption)
                        .foregroundStyle(Palette.pencil)
                }
            }
            .tint(Palette.signal)

            if !config.backupsUntilDone {
                HStack {
                    Text("How many")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    CountStepper(value: $config.backupCount, range: 0...20)
                }
                .transition(.opacity)
            }

            if config.hasBackups {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Every")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.ink)
                    if typeSize.isAccessibilitySize {
                        Picker("Every", selection: $config.backupIntervalMinutes) {
                            ForEach([1, 2, 3, 5], id: \.self) { Text("\($0) minute\($0 == 1 ? "" : "s")").tag($0) }
                        }
                        .pickerStyle(.menu)
                        .tint(Palette.ink)
                    } else {
                        Picker("Every", selection: $config.backupIntervalMinutes) {
                            ForEach([1, 2, 3, 5], id: \.self) { Text("\($0) min").tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                }
                .transition(.opacity)
                .sensoryFeedback(.selection, trigger: config.backupIntervalMinutes)
            }

            Divider().overlay(Palette.rule)

            let checkLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout())
            checkLayout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wake-up check")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Palette.ink)
                    Text("Confirm within 2 min or missions reset")
                        .font(.caption)
                        .foregroundStyle(Palette.pencil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("Wake-up check", selection: $config.wakeCheckMinutes) {
                    ForEach(AlarmConfig.wakeCheckChoices, id: \.self) { minutes in
                        Text(minutes == 0 ? "Off" : "\(minutes) min after").tag(minutes)
                    }
                }
                .pickerStyle(.menu)
                .tint(Palette.signalText)
                .sensoryFeedback(.selection, trigger: config.wakeCheckMinutes)
            }

            if !config.hasBackups {
                Text("No backups: Stop ends it. Add some if you tend to tap Stop and fall back asleep.")
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Actions

    private func save() {
        if isNew { config.enabled = true }
        guard store.upsert(config) else { lockedWhileEditing = true; return }
        let when = nextRing.map { dayStamp($0).lowercased() } ?? ""
        AccessibilityNotification.Announcement("\(config.missionSummary) alarm saved for \(when) at \(config.timeText)").post()
        Task {
            await AlarmScheduler.requestAuthorization()
            await AlarmScheduler.sync()
        }
        dismiss()
    }

    private var registerSheet: some View {
        NavigationStack {
            CodeScannerView { payload in
                config.scanPayload = payload
                if !config.usesScan, config.missions.count < AlarmConfig.maxMissions {
                    config.missions.append(MissionStep(kind: .scan))
                }
                registeringCode = false
            }
            .ignoresSafeArea()
            .navigationTitle("Scan your code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { registeringCode = false }
                }
            }
        }
    }
}

/// [–]  10  [+] with a monospaced readout.
private struct CountStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack(spacing: 6) {
            step("minus", -1)
            Text("\(value)")
                .font(.system(.title2, design: .monospaced).weight(.bold))
                .foregroundStyle(Palette.ink)
                .frame(minWidth: 36)
                .contentTransition(.numericText(value: Double(value)))
            step("plus", 1)
        }
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Backups")
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(value + 1, range.upperBound)
            case .decrement: value = max(value - 1, range.lowerBound)
            @unknown default: break
            }
        }
    }

    private func step(_ symbol: String, _ delta: Int) -> some View {
        let next = value + delta
        return Button {
            value = next
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .frame(width: 44, height: 44)
                .foregroundStyle(Palette.ink)
                .overlay(Circle().stroke(Palette.faint, lineWidth: 1))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!range.contains(next))
        .opacity(range.contains(next) ? 1 : 0.35)
    }
}
