import Foundation

/// The reverse's geometry for one recorded morning, per attempt and from the record alone (never
/// from the editable alarm, so it survives the alarm being edited or erased). Times are seconds
/// from the morning's first ring.
struct FoilHistoryMap: Equatable {
    /// Everything on the reverse that can be touched, each with its own identity.
    enum Pick: Hashable {
        case trace(UUID)
        /// An attempt's finish (or where it was left).
        case endpoint(UUID, attempt: Int)
        /// A backup Rise saw ring (ordinal in its chain).
        case backup(UUID, attempt: Int, ordinal: Int)
        /// A backup armed whose delivery is unknown.
        case armed(UUID, attempt: Int, ordinal: Int)
        /// That attempt's wake-up check (a paired print, or an open one).
        case check(UUID, attempt: Int)
        /// A restarted attempt's segment.
        case restart(UUID, attempt: Int)
        case emergency(UUID)

        var id: UUID {
            switch self {
            case .trace(let i), .endpoint(let i, _), .backup(let i, _, _), .armed(let i, _, _), .check(let i, _),
                 .restart(let i, _), .emergency(let i): i
            }
        }
    }

    struct Segment: Equatable {
        var attempt: Int
        var from: TimeInterval
        var to: TimeInterval
        /// Finished (an endpoint) rather than left open or stopped.
        var finished: Bool
    }

    struct Hole: Equatable {
        var attempt: Int
        var ordinal: Int
        /// The appointment.
        var at: TimeInterval
        /// Rise has evidence it rang (otherwise: armed, delivery unknown).
        var known: Bool
        var observedAt: Date?
        var evidence: RingEvidence? = nil
        /// Delivery at the appointment is known (seen alerting within a minute of it): a solid hole
        /// at `at`. Otherwise a rung backup is an outline at its appointment with a solid mark where
        /// the evidence was observed (`actionAt`).
        var delivered: Bool = false
        var actionAt: TimeInterval? = nil

        /// How close to its appointment an alert must be seen for its delivery time to count as known.
        static let deliveryWindow: TimeInterval = 60
    }

    struct Check: Equatable {
        var attempt: Int
        var rang: TimeInterval?
        var at: TimeInterval
        var passed: Bool
        /// This morning's confirming contact (paired with the record's evening print).
        var waking: TouchPrint?
    }

    var segments: [Segment] = []
    var holes: [Hole] = []
    var checks: [Check] = []
    var emergency: TimeInterval?
    /// Last night's contact as it was when the morning rang.
    var evening: TouchPrint?

    init(_ r: WakeRecord) {
        // Older records kept no attempt: a mark belongs to the attempt after the missed checks before it.
        var legacy = 0
        let marks: [WakeMark] = (r.marks ?? []).enumerated()
            .sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }
            .map { _, m in
                var m = m
                if m.attempt == nil {
                    m.attempt = legacy
                    if m.kind == .checkMissed { legacy += 1 }
                }
                return m
            }
        func off(_ d: Date) -> TimeInterval { d.timeIntervalSince(r.ringAt) }
        evening = r.eveningPrint
        let attempts = Set(marks.map(\.attemptIndex)).union([0]).sorted()
        for a in attempts {
            let mine = marks.filter { $0.attemptIndex == a }
            // Where the attempt began: the first ring, or the deadline of the check it restarted after.
            let from: TimeInterval
            if a == 0 { from = 0 }
            else if let missed = marks.last(where: { $0.kind == .checkMissed && $0.attemptIndex == a - 1 }) { from = off(missed.at) }
            else { from = mine.map { off($0.at) }.min() ?? 0 }
            let finish = mine.first { $0.kind == .finished || $0.kind == .restartDone }
            let stop = mine.first { $0.kind == .emergency }
            var to: TimeInterval
            var finished = false
            if let finish { to = off(finish.at); finished = true }
            else if let stop, mine.allSatisfy({ ![.checkRang, .checkPassed, .checkMissed].contains($0.kind) }) { to = off(stop.at) }
            else if a == 0, !marks.contains(where: { $0.kind == .finished }), let up = r.upAfter, r.outcome == .done || attempts.count > 1 {
                // Older records: the first attempt ended when the record says it was done.
                to = up; finished = true
            } else {
                to = mine.filter { ![.checkRang, .checkPassed, .checkMissed].contains($0.kind) }.map { off($0.at) }.max() ?? from
            }
            segments.append(Segment(attempt: a, from: from, to: max(to, from), finished: finished))
            for m in mine where m.kind == .backup || m.kind == .armed {
                var h = Hole(attempt: a, ordinal: m.ordinal ?? (holes.filter { $0.attempt == a }.count + 1),
                             at: off(m.at), known: m.kind == .backup, observedAt: m.observedAt, evidence: m.evidence)
                if h.known {
                    let seen = m.observedAt.map { $0.timeIntervalSince(m.at) }
                    if let seen, m.evidence == .alerting, seen >= -1, seen <= Hole.deliveryWindow {
                        h.delivered = true
                    } else if let o = m.observedAt {
                        h.actionAt = off(o)
                    } else {
                        // Older records kept no observation time: the ring is known, its time is not.
                        h.actionAt = nil
                    }
                }
                holes.append(h)
            }
            if let passed = mine.last(where: { $0.kind == .checkPassed }) {
                checks.append(Check(attempt: a, rang: mine.last { $0.kind == .checkRang }.map { off($0.at) },
                                    at: off(passed.at), passed: true, waking: passed.print))
            } else if let missed = mine.last(where: { $0.kind == .checkMissed }) {
                checks.append(Check(attempt: a, rang: mine.last { $0.kind == .checkRang }.map { off($0.at) },
                                    at: off(missed.at), passed: false, waking: nil))
            }
        }
        if r.outcome == .escaped {
            emergency = marks.last { $0.kind == .emergency }.map { off($0.at) } ?? r.upAfter
        }
        // A record that kept only a count (older builds) has no times: nothing is invented for it.
        if marks.isEmpty, r.upAfter == nil { segments = [] }
    }

    /// The whole morning's extent.
    var end: TimeInterval? {
        let all = segments.map(\.to) + checks.map(\.at) + [emergency].compactMap { $0 }
        return all.max()
    }

    /// Every individually selectable element of the morning.
    func picks(_ id: UUID) -> [Pick] {
        var out: [Pick] = []
        for s in segments {
            out.append(.endpoint(id, attempt: s.attempt))
            if s.attempt > 0 { out.append(.restart(id, attempt: s.attempt)) }
        }
        for h in holes { out.append(h.known ? .backup(id, attempt: h.attempt, ordinal: h.ordinal) : .armed(id, attempt: h.attempt, ordinal: h.ordinal)) }
        for c in checks { out.append(.check(id, attempt: c.attempt)) }
        if emergency != nil { out.append(.emergency(id)) }
        return out
    }
}
