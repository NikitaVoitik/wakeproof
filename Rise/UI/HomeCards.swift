import SwiftUI

/// A card of the Reedglass system: a mineral slab with content on top and,
/// optionally, a band of fluted glass flush along its bottom edge.
struct Slab<Content: View, Band: View>: View {
    var corner: CGFloat = 24
    var fill: Color = Palette.paper
    var stroke: Color = Palette.rule
    var strokeWidth: CGFloat = 1
    var padding: CGFloat = 20
    var bandHeight: CGFloat = 0
    @ViewBuilder var content: Content
    @ViewBuilder var band: Band

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(padding)
            if bandHeight > 0 {
                band.frame(height: bandHeight)
            }
        }
        .background(fill)
        .clipShape(.rect(cornerRadius: corner))
        .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(stroke, lineWidth: strokeWidth))
    }
}

extension Slab where Band == EmptyView {
    init(corner: CGFloat = 24, fill: Color = Palette.paper, stroke: Color = Palette.rule, strokeWidth: CGFloat = 1,
         padding: CGFloat = 20, @ViewBuilder content: () -> Content) {
        self.init(corner: corner, fill: fill, stroke: stroke, strokeWidth: strokeWidth, padding: padding, bandHeight: 0,
                  content: content, band: { EmptyView() })
    }
}

/// The caption under a band: what follows the main ring, and until when.
struct StripCaption: View {
    let config: AlarmConfig
    var color: Color = Palette.pencil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout())
        layout {
            Text(config.stripSpec)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            if config.backupCount > 0 || config.backupsUntilDone {
                Text(config.stripRange).monospacedDigit()
            }
        }
        .font(.footnote)
        .foregroundStyle(color)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// "Math → Walk  ↻ +10 min" as small pills; wraps onto lines at large sizes.
struct MissionPills: View {
    let config: AlarmConfig
    var dark = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let steps = config.missionSteps
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) { pills(steps) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { pills(steps) }
                    VStack(alignment: .leading, spacing: 6) { pills(steps) }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Missions: \(steps.map(\.kind.chipTitle).joined(separator: ", then "))" +
                            (config.wakeCheckMinutes > 0 ? ". Wake-up check \(config.wakeCheckMinutes) minutes after" : ""))
    }

    @ViewBuilder
    private func pills(_ steps: [MissionStep]) -> some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            HStack(spacing: 6) {
                if index > 0 && !typeSize.isAccessibilitySize {
                    Image(systemName: "arrow.right").font(.caption2.weight(.bold)).foregroundStyle(Palette.tertiary)
                }
                pill(step.kind.chipTitle, systemImage: step.kind.systemImage)
            }
        }
        if config.wakeCheckMinutes > 0 {
            pill("Check +\(config.wakeCheckMinutes) min", systemImage: "arrow.uturn.backward")
        }
    }

    private func pill(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.medium))
            .foregroundStyle(dark ? Palette.bone : Palette.ink)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(dark ? Color.white.opacity(0.08) : Palette.raised, in: .capsule)
    }
}

/// The alarm that rings next: a monumental time over a band of fluted glass.
/// Alarms that ring at the same moment share the card.
struct FeaturedTicket: View {
    let config: AlarmConfig
    let next: Date?
    var companions: [AlarmConfig] = []
    let onToggle: (AlarmConfig, Bool) -> Void
    var onEdit: (AlarmConfig) -> Void = { _ in }

    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 80
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    private var grouped: Bool { !companions.isEmpty }

    var body: some View {
        Slab(bandHeight: 64) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    eyebrow
                    Spacer(minLength: 8)
                    if !grouped { AlarmToggle(enabled: config.enabled, onToggle: { onToggle(config, $0) }) }
                }
                Text(config.timeText)
                    .font(.clock(min(timeSize, 100)))
                    .tracking(-2)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .foregroundStyle(config.enabled ? Palette.ink : Palette.tertiary)
                    .contentTransition(.numericText())
                    .padding(.vertical, -6)
                if grouped {
                    VStack(spacing: 0) {
                        ForEach([config] + companions) { alarm in
                            Divider().overlay(Palette.rule)
                            row(alarm)
                        }
                    }
                } else {
                    MetaLine(config: config)
                    MissionPills(config: config)
                    StripCaption(config: config)
                        .padding(.top, 2)
                        .accessibilityLabel(config.stripAccessibility)
                }
            }
        } band: {
            config.band(dark: scheme == .dark)
        }
    }

    @ViewBuilder
    private var eyebrow: some View {
        if let next {
            let day = grouped ? "Next · \(dayStamp(next)) · \(companions.count + 1) alarms" : "Next · \(dayStamp(next))"
            if typeSize.isAccessibilitySize || grouped {
                VStack(alignment: .leading, spacing: 2) {
                    Stamp(typeSize.isAccessibilitySize ? dayStamp(next) : day, color: Palette.signalText)
                    Stamp(untilText(next), color: Palette.pencil)
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            } else {
                Stamp("\(day) · \(untilText(next))", color: Palette.signalText)
            }
        } else {
            Stamp("Off")
        }
    }

    private func row(_ alarm: AlarmConfig) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Button { onEdit(alarm) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    MetaLine(config: alarm)
                    MissionPills(config: alarm)
                    alarm.band(dark: scheme == .dark)
                        .frame(height: 12)
                        .clipShape(.capsule)
                    Text(alarm.stripShort)
                        .font(.footnote)
                        .foregroundStyle(Palette.pencil)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edits this alarm")
            AlarmToggle(enabled: alarm.enabled, onToggle: { onToggle(alarm, $0) })
        }
        .padding(.vertical, 10)
    }
}

/// Every other alarm: a smaller slab with a slim band of its glass.
struct CompactTicket: View {
    let config: AlarmConfig
    /// Its mission is pending right now (the live card above covers it).
    var pending = false
    let onToggle: (Bool) -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 40
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Slab(corner: 20, padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center) {
                    Text(config.timeText)
                        .font(.clock(min(timeSize, 56)))
                        .tracking(-1)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(config.enabled ? Palette.ink : Palette.tertiary)
                    Spacer(minLength: 8)
                    AlarmToggle(enabled: config.enabled, onToggle: onToggle)
                        .disabled(pending)
                }
                if pending {
                    Stamp("● Mission pending · finish it above", color: Palette.signalText)
                }
                MetaLine(config: config, withMissions: true)
                config.band(dark: scheme == .dark)
                    .frame(height: 18)
                    .clipShape(.rect(cornerRadius: 9))
                    .padding(.top, 2)
                Text(config.stripShort)
                    .font(.footnote)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(config.stripAccessibility)
            }
        }
    }
}

/// "Weekday wake · Weekdays"; one line when it fits, stacked when it doesn't.
struct MetaLine: View {
    let config: AlarmConfig
    var withMissions = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                if hasName {
                    name
                    Text("·")
                }
                Text(config.repeatText)
                if withMissions {
                    Text("·")
                    Text(config.missionSummary)
                }
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                if hasName { name }
                Text(config.repeatText)
                if withMissions { Text(config.missionSummary) }
            }
        }
        .font(.subheadline)
        .foregroundStyle(Palette.pencil)
    }

    private var hasName: Bool { !config.label.trimmingCharacters(in: .whitespaces).isEmpty }

    private var name: some View {
        Text(config.displayLabel).fontWeight(.semibold).foregroundStyle(Palette.ink)
    }
}

struct AlarmToggle: View {
    let enabled: Bool
    let onToggle: (Bool) -> Void

    var body: some View {
        Toggle("Alarm on", isOn: Binding(get: { enabled }, set: { value in
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { onToggle(value) }
        }))
            .labelsHidden()
            .tint(Palette.signal)
            .sensoryFeedback(.impact(weight: enabled ? .medium : .light), trigger: enabled)
    }
}

/// A chain of missions as a row of lenses: cleared ones are clear sage glass,
/// the current one is lit, the ones ahead are still fluted.
struct ChainLenses: View {
    let steps: [MissionStep]
    var solved = 0
    var current: Int? = nil
    var height: CGFloat = 30
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                lens(step.kind, state: index < solved ? 0 : index == current ? 1 : 2)
            }
        }
        .frame(height: max(height, typeSize.isAccessibilitySize ? 40 : height))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    @ViewBuilder
    private func lens(_ kind: MissionKind, state: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        switch state {
        case 0:
            Image(systemName: "checkmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Palette.ok)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.okDeep, in: shape)
                .overlay(shape.strokeBorder(Palette.ok, lineWidth: 1))
        case 1:
            Label(kind.chipTitle, systemImage: kind.systemImage)
                .labelStyle(CompactLabelStyle(showTitle: steps.count <= 3 && !typeSize.isAccessibilitySize))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.signal)
                .lineLimit(1)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.signal.opacity(0.14), in: shape)
                .overlay(shape.strokeBorder(Palette.signal, lineWidth: 1.5))
        default:
            ReedBand(light: DawnLight.at(minutes: 420).dimmed(0.4), rib: 7, shift: 0)
                .clipShape(shape)
                .overlay {
                    Image(systemName: kind.systemImage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Palette.bone.opacity(0.75))
                }
        }
    }

    private var accessibilityText: String {
        let names = steps.map(\.kind.chipTitle).joined(separator: ", then ")
        guard solved > 0 else { return "Missions: \(names)" }
        return "Missions: \(names). \(min(solved, steps.count)) of \(steps.count) done"
    }
}

private struct CompactLabelStyle: LabelStyle {
    var showTitle: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if showTitle { configuration.title }
        }
    }
}

/// The main alarm rang and was stopped; backups are still coming until the
/// missions are done. Always dark, with an ember rim, so it outranks everything.
struct LiveTicket: View {
    let config: AlarmConfig
    let session: WakeSession
    /// Missions of the chain already solved this morning.
    var progress = 0
    let onStart: () -> Void

    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 40
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let now = Date()
        let next = session.nextBackup(after: now)
        let remaining = session.remainingBackups(at: now)
        let fired = session.firedBackups(at: now)
        let confirming = session.acceptsConfirmation(at: now)
        let steps = config.missionSteps
        let current = min(progress, steps.count - 1)
        let resume = steps[current].kind
        let what = session.phase == .check ? (confirming ? "wake-up check" : "check missed") : "backups active"
        let rib = config.reedRib
        let total = session.count ?? fired + 12

        Slab(fill: Color(white: 0.07), stroke: Palette.signal, strokeWidth: 1.5, bandHeight: 28) {
            VStack(alignment: .leading, spacing: 14) {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 2) {
                        Stamp("● \(config.displayLabel) · \(config.timeText)", color: Palette.signal)
                        Stamp(what, color: Palette.signal)
                    }
                } else {
                    Stamp("● \(config.displayLabel) · \(config.timeText) · \(what)", color: Palette.signal)
                }
                if steps.count > 1, session.phase == .mission {
                    ChainLenses(steps: steps, solved: progress, current: current)
                }
                if let next, next.timeIntervalSinceNow < 15 {
                    Text(confirming ? "Backups start any second" : "Next ring any second")
                        .font(.title2.bold())
                        .foregroundStyle(Palette.ink)
                } else if let next {
                    Text("\(confirming ? "Backups start at" : "Next ring at") \(Text(next.formatted(date: .omitted, time: .shortened)).font(.clock(min(ringSize, 60))).foregroundStyle(Palette.ink))")
                        .font(.headline)
                        .foregroundStyle(Palette.pencil)
                        .minimumScaleFactor(0.7)
                } else {
                    Text("No more backups scheduled.")
                        .font(.headline)
                        .foregroundStyle(Palette.ink)
                }
                Button(action: onStart) {
                    Label(confirming ? "I'm up" : steps.count > 1 ? "\(resume.resumeTitle) (\(current + 1)/\(steps.count))" : resume.resumeTitle,
                          systemImage: confirming ? "sun.max.fill" : resume.systemImage)
                        .font(.title3.weight(.semibold))
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(Palette.onSignal)
                        .background(Palette.signal, in: .rect(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                Text(confirming ? "Hold I'm up before then, or the full mission is back."
                     : remaining.map { "\($0) backup\($0 == 1 ? "" : "s") still scheduled until you finish." }
                     ?? "Backups keep ringing until you finish.")
                    .font(.subheadline)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } band: {
            ReedBand(light: config.dawn.dimmed(0.75), rib: rib, ribs: Double(total) + 1,
                     horizon: session.isOpenEnded ? 1.2 : 0, dimmed: CGFloat(fired + 1) * rib, shift: 0)
                .accessibilityElement()
                .accessibilityLabel("\(fired) backups have rung, \(remaining.map(String.init) ?? "more") still to go")
        }
        .environment(\.colorScheme, .dark)
    }
}

/// The wake-up check is armed: an echo of the morning, waiting above it.
struct CheckTicket: View {
    let config: AlarmConfig
    let session: WakeSession

    var body: some View {
        ReturnTicket(label: config.displayLabel, time: session.occurrence)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Wake-up check at \(session.occurrence.formatted(date: .omitted, time: .shortened)), \(untilText(session.occurrence)). When it rings, open Meet Me Here and hold I'm up within 2 minutes.")
    }
}

/// The wake-up check card: a thin prism of clear-to-ember light down its edge.
struct ReturnTicket: View {
    let label: String
    let time: Date
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 40
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Slab(corner: 20, padding: 16) {
            HStack(alignment: .top, spacing: 14) {
                LinearGradient(colors: [Palette.ok, Palette.emberGlow, Palette.signal], startPoint: .top, endPoint: .bottom)
                    .frame(width: 6)
                    .clipShape(.capsule)
                VStack(alignment: .leading, spacing: 4) {
                    if typeSize.isAccessibilitySize {
                        Stamp("Wake-up check", color: Palette.signalText)
                        Stamp(untilText(time))
                    } else {
                        Stamp("Wake-up check · \(untilText(time))", color: Palette.signalText)
                    }
                    Text(time.formatted(date: .omitted, time: .shortened))
                        .font(.clock(min(timeSize, 56)))
                        .tracking(-1)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                        .foregroundStyle(Palette.ink)
                    Text("When it rings, open Meet Me Here and hold **I'm up** within 2 minutes. Miss it and \(label)'s backups and missions start over.")
                        .font(.subheadline)
                        .foregroundStyle(Palette.pencil)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// A small note pinned above the cards (permission, signing).
struct Notice<Actions: View>: View {
    let systemImage: String
    let title: String
    let message: String
    var tint: Color = Palette.signal
    var disclosure = false
    @ViewBuilder var actions: Actions

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        VStack(alignment: .leading, spacing: 12) {
            layout {
                Image(systemName: systemImage).foregroundStyle(tint).font(.title3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).foregroundStyle(Palette.ink)
                    Text(message).font(.subheadline).foregroundStyle(Palette.pencil)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if disclosure {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.pencil)
                        .accessibilityHidden(true)
                }
            }
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Palette.paper, in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(tint, lineWidth: 1))
    }
}

// MARK: - Signing expiry

enum ExpiryTier {
    case healthy, soon, critical

    init(remaining: TimeInterval) {
        if remaining > 48 * 3600 { self = .healthy } else if remaining > 6 * 3600 { self = .soon } else { self = .critical }
    }

    var color: Color {
        switch self {
        case .healthy: Palette.ok
        case .soon: Palette.warn
        case .critical: Palette.error
        }
    }
}

/// "5 days left", "19 hours left", "Expired".
func expiryText(_ remaining: TimeInterval) -> String {
    if remaining <= 0 { return "Expired" }
    if remaining < 48 * 3600 {
        let h = max(Int(remaining / 3600), 1)
        return "\(h) hour\(h == 1 ? "" : "s") left"
    }
    return "\(Int(remaining / 86_400)) days left"
}

/// "5d", "19h".
func expiryShort(_ remaining: TimeInterval) -> String {
    if remaining <= 0 { return "expired" }
    return remaining >= 86_400 ? "\(Int(remaining / 86_400))d" : "\(max(Int(remaining / 3600), 1))h"
}

/// Seven segments, one per day of a free-signing profile.
struct ExpiryGauge: View {
    let remaining: TimeInterval
    var segmentHeight: CGFloat = 12
    var showsText = true
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let days = remaining / 86_400
        let tier = ExpiryTier(remaining: remaining)
        HStack(spacing: 6) {
            if showsText, !typeSize.isAccessibilitySize {
                Stamp("Install")
            }
            HStack(spacing: 2.5) {
                ForEach(0..<7, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(Double(i) < days ? tier.color : Palette.faint)
                        .frame(width: segmentHeight / 2, height: segmentHeight)
                }
            }
            if showsText {
                Text(expiryShort(remaining))
                    .font(.printed)
                    .foregroundStyle(tier == .healthy ? Palette.pencil : tier.color)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Install expires: \(expiryText(remaining))")
    }
}
