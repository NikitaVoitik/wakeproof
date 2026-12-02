import SwiftUI

/// Past mornings: how long getting up took, how many backups it needed, and
/// whether the wake-up check caught you.
struct HistoryView: View {
    @Environment(AlarmStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let records = Array(store.state.history.reversed())
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if records.isEmpty {
                        Text("Nothing yet. Each morning shows up here once you've finished, or stopped, its missions.")
                            .font(.subheadline)
                            .foregroundStyle(Palette.pencil)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)
                    } else {
                        summary(Array(records.prefix(14)))
                        Stamp("Mornings")
                            .padding(.top, 6)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(records) { row($0) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(Palette.desk.ignoresSafeArea())
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    // MARK: Ribbon

    private func summary(_ recent: [WakeRecord]) -> some View {
        let finished = recent.filter { $0.outcome == .done }
        let ups = finished.compactMap(\.upAfter)
        let rung = recent.map(\.backupsRung)
        let checks = recent.compactMap(\.check)
        let escapes = recent.filter { $0.outcome == .escaped }.count
        let unfinished = recent.filter { $0.outcome == .unfinished }.count

        return Slab {
            VStack(alignment: .leading, spacing: 16) {
                Stamp("Last \(recent.count) morning\(recent.count == 1 ? "" : "s")")
                    .accessibilityAddTraits(.isHeader)
                MorningRibbon(records: Array(recent.reversed()))
                let cells = [
                    ("Up after", ups.isEmpty ? "–" : WakeRecord.duration(median(ups)), "median of \(finished.count)"),
                    ("Backups", rung.isEmpty ? "–" : String(format: "%.1f", Double(rung.reduce(0, +)) / Double(rung.count)), "per morning"),
                    ("Checks", checks.isEmpty ? "–" : "\(checks.filter { $0 == .passed }.count)/\(checks.count)", "passed"),
                ]
                let layout = typeSize >= .xxxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                layout {
                    ForEach(cells, id: \.0) { metric($0.0, $0.1, $0.2) }
                }
                if escapes + unfinished > 0 {
                    Text([escapes > 0 ? "\(escapes) emergency stop\(escapes == 1 ? "" : "s")" : nil,
                          unfinished > 0 ? "\(unfinished) never finished" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.error)
                }
                Divider().overlay(Palette.rule)
                Text(verdict(ups: ups, rung: rung, checks: checks, misses: escapes + unfinished, count: recent.count))
                    .font(.subheadline)
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func metric(_ label: String, _ value: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Palette.pencil)
            Text(value)
                .font(.title2.weight(.semibold).monospacedDigit())
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(note)
                .font(.caption)
                .foregroundStyle(Palette.pencil)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Palette.raised, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    /// One plain sentence on whether the setup is working.
    private func verdict(ups: [TimeInterval], rung: [Int], checks: [WakeRecord.Check], misses: Int, count: Int) -> String {
        let missed = checks.filter { $0 == .missed }.count
        if misses * 3 >= count, count >= 3 { return "Several mornings didn't get finished. Make the missions easier, or turn on the wake-up check." }
        if missed > 0, missed * 3 >= checks.count { return "The wake-up check keeps catching you dozing off. Try a harder last mission." }
        if !rung.isEmpty, Double(rung.reduce(0, +)) / Double(rung.count) >= 4 {
            return "You need a lot of backups. A harder first mission or a shorter interval would get you up sooner."
        }
        if let typical = ups.isEmpty ? nil : median(ups), typical <= 5 * 60 { return "Up within minutes. The setup is working." }
        return "Each morning is added when you finish, or stop, its missions."
    }

    private func median(_ values: [TimeInterval]) -> TimeInterval {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    // MARK: Mornings

    /// One morning: a strip of its glass down the edge, how it ended, what it took.
    private func row(_ r: WakeRecord) -> some View {
        HStack(alignment: .top, spacing: 14) {
            MorningGlass(record: r)
                .frame(width: 6)
                .clipShape(.capsule)
            VStack(alignment: .leading, spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        date(r)
                        Spacer(minLength: 8)
                        badge(r)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        date(r)
                        badge(r)
                    }
                }
                Text("\(r.ringAt.formatted(date: .omitted, time: .shortened)) · \(r.label)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(Palette.pencil)
                HStack(spacing: 6) {
                    ForEach(Array(r.missions.enumerated()), id: \.offset) { _, step in
                        Image(systemName: step.kind.systemImage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Palette.pencil)
                            .frame(width: 24, height: 24)
                            .background(Palette.raised, in: .circle)
                    }
                }
                .accessibilityHidden(true)
                Text(detail(r))
                    .font(.subheadline)
                    .foregroundStyle(Palette.pencil)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.paper, in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Palette.rule, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func date(_ r: WakeRecord) -> some View {
        Text(r.ringAt.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
            .font(.headline)
            .foregroundStyle(Palette.ink)
    }

    private func detail(_ r: WakeRecord) -> String {
        let backups = r.backupsRung == 0 ? "no backups needed" : "\(r.backupsRung) backup\(r.backupsRung == 1 ? "" : "s") rang"
        switch r.outcome {
        case .done:
            var parts = ["Up after \(r.upAfter.map(WakeRecord.duration) ?? "?")", backups]
            if let t = r.missionTime, t >= 1 { parts.append("missions took \(WakeRecord.duration(t))") }
            return parts.joined(separator: " · ")
        case .escaped:
            return "Emergency stop after \(r.upAfter.map(WakeRecord.duration) ?? "?") · \(backups)"
        case .unfinished:
            return "Never finished · \(backups)"
        }
    }

    private func badge(_ r: WakeRecord) -> some View {
        let (text, color) = r.status
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.12), in: .capsule)
    }
}

extension WakeRecord {
    /// "Checked", "Stopped"… and its colour.
    var status: (String, Color) {
        switch (outcome, check) {
        case (.escaped, _): ("Stopped", Palette.warn)
        case (.unfinished, _): ("Unfinished", Palette.error)
        case (_, .passed?): ("Checked", Palette.ok)
        case (_, .missed?): ("Check missed", Palette.error)
        case (_, nil) where checkMinutes > 0: ("Check due", Palette.pencil)
        default: ("Done", Palette.ok)
        }
    }

    /// A clean morning: done with at most one backup, and no missed check.
    var isClean: Bool { outcome == .done && backupsRung <= 1 && check != .missed }
}

/// A morning's glass: clear sage when it was clean, fluted ember as dense as the
/// backups it needed, crimson when it was stopped or never finished.
struct MorningGlass: View {
    let record: WakeRecord

    var body: some View {
        if record.outcome != .done {
            ReedBand(light: .override, rib: 6, shift: 0)
        } else if record.isClean {
            ReedBand(light: .clarity, rib: 10, amplitude: 0, shift: 0)
        } else {
            ReedBand(light: .at(minutes: 420), rib: max(3, 9 - CGFloat(min(record.backupsRung, 6))), shift: 0)
        }
    }
}

/// Up to 14 mornings as glass columns, oldest on the left. Tap one to read it.
struct MorningRibbon: View {
    let records: [WakeRecord]
    @State private var selected: UUID?
    @ScaledMetric(relativeTo: .body) private var tall: CGFloat = 96

    var body: some View {
        let current = records.first { $0.id == selected } ?? records.last
        VStack(alignment: .leading, spacing: 10) {
            if let current {
                Text(readout(current))
                    .font(.footnote.weight(.medium).monospacedDigit())
                    .foregroundStyle(Palette.pencil)
                    .contentTransition(.opacity)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(records) { r in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { selected = r.id }
                    } label: {
                        MorningGlass(record: r)
                            .frame(height: height(r))
                            .clipShape(.rect(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7)
                                .strokeBorder(Palette.ink.opacity(r.id == current?.id ? 0.8 : 0), lineWidth: 1.5))
                            .frame(maxWidth: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(readout(r))
                }
            }
            .frame(height: min(tall, 120), alignment: .bottom)
            .sensoryFeedback(.selection, trigger: selected)
        }
    }

    private func height(_ r: WakeRecord) -> CGFloat {
        let h = min(tall, 120)
        if r.outcome != .done { return h * 0.34 }
        if r.isClean { return h }
        return h * max(0.55, 0.85 - CGFloat(r.backupsRung) * 0.04)
    }

    private func readout(_ r: WakeRecord) -> String {
        let day = r.ringAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let backups = "\(r.backupsRung) backup\(r.backupsRung == 1 ? "" : "s")"
        if r.outcome == .done, let up = r.upAfter { return "\(day) · up after \(WakeRecord.duration(up)) · \(backups)" }
        return "\(day) · \(r.status.0) · \(backups)"
    }
}
