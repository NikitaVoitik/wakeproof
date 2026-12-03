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
        /// Where a rung backup was observed (seen alerting, its Stop, its Mission), at its own time.
        case observation(UUID, attempt: Int, ordinal: Int)
        /// That attempt's wake-up check (a paired print, or an open one).
        case check(UUID, attempt: Int)
        /// Where that attempt's check was observed (seen alerting, its Stop, its Mission), at its own time.
        case checkObservation(UUID, attempt: Int)
        /// A restarted attempt's segment.
        case restart(UUID, attempt: Int)
        case emergency(UUID)

        var id: UUID {
            switch self {
            case .trace(let i), .endpoint(let i, _), .backup(let i, _, _), .armed(let i, _, _), .observation(let i, _, _), .check(let i, _),
                 .checkObservation(let i, _), .restart(let i, _), .emergency(let i): i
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
        /// Delivery itself has a timestamp: a solid hole placed exactly there (`deliveredAt`).
        /// Otherwise a rung backup is an open outline at its appointment, with the observation
        /// (seen alerting, its Stop, its Mission) a mark of its own at `actionAt`: it rang by then.
        var delivered: Bool = false
        var actionAt: TimeInterval? = nil
        /// When delivery began, where it was timestamped.
        var deliveredAt: TimeInterval? = nil
    }

    struct Check: Equatable {
        var attempt: Int
        /// When the check began ringing, only where delivery has its own timestamp.
        var rang: TimeInterval?
        /// The answer (or stop, or the closing of the window).
        var at: TimeInterval
        var passed: Bool
        /// This morning's confirming contact (paired with the record's evening print).
        var waking: TouchPrint?
        /// The check's own appointment, kept open where its delivery time is not known.
        var appointment: TimeInterval? = nil
        /// When Rise saw the check alerting (or its own Stop or Mission action), and how: it rang by
        /// then. Never inferred from the answer, a stop or the closing of the window.
        var seenAt: TimeInterval? = nil
        var seenBy: RingEvidence? = nil
    }

    /// A check's alert as Rise saw it (or its own Stop or Mission action): a mark of its own at
    /// its own time, apart from the appointment and from whatever outcome followed.
    struct CheckSighting: Equatable {
        var attempt: Int
        /// The check's appointment.
        var appointment: TimeInterval
        /// When it was seen.
        var at: TimeInterval
        var evidence: RingEvidence?
    }

    var segments: [Segment] = []
    var holes: [Hole] = []
    var checks: [Check] = []
    var checkSightings: [CheckSighting] = []
    var emergency: TimeInterval?
    /// The appointment of a check the emergency stop cancelled (during its window, or before it rang).
    var stoppedCheck: TimeInterval?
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
                    // Only a timestamped delivery places the ring itself. Seeing it (however soon
                    // after its appointment) proves only that it rang by then.
                    if let d = m.deliveredAt {
                        h.delivered = true
                        h.deliveredAt = off(d)
                    }
                    // Older records kept no observation time: the ring is known, its time is not.
                    h.actionAt = m.observedAt.map(off)
                }
                holes.append(h)
            }
            // A check: its appointment stays open unless its delivery was timestamped; the answer
            // (or the stop) is placed at its own time.
            let rang = mine.last { $0.kind == .checkRang }
            let rangAt = rang?.deliveredAt.map(off)
            // The sighting is its own mark whatever followed it: an answer, a miss or a stop.
            if let rang, let seen = rang.observedAt {
                checkSightings.append(CheckSighting(attempt: a, appointment: off(rang.appointment ?? rang.at), at: off(seen), evidence: rang.evidence))
            }
            func appointment(_ m: WakeMark) -> TimeInterval? { (m.appointment ?? rang?.at).map(off) }
            if let passed = mine.last(where: { $0.kind == .checkPassed }) {
                checks.append(Check(attempt: a, rang: rangAt, at: off(passed.at), passed: true, waking: passed.print,
                                    appointment: appointment(passed), seenAt: rang?.observedAt.map(off), seenBy: rang?.evidence))
            } else if let missed = mine.last(where: { $0.kind == .checkMissed }) {
                checks.append(Check(attempt: a, rang: rangAt, at: off(missed.at), passed: false, waking: nil,
                                    appointment: appointment(missed), seenAt: rang?.observedAt.map(off), seenBy: rang?.evidence))
            } else if let stop = mine.last(where: { $0.kind == .emergency }), let appt = stop.appointment ?? rang?.at {
                // Stopped during (or before) the check: its appointment is kept; the cut is the stop.
                stoppedCheck = off(appt)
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
        let all = segments.map(\.to) + checks.map(\.at) + checkSightings.map(\.at) + [emergency].compactMap { $0 }
        return all.max()
    }

    /// Backups Rise has evidence rang in one attempt.
    func rang(attempt: Int) -> Int { holes.filter { $0.attempt == attempt && $0.known }.count }

    /// Every individually selectable element of the morning.
    func picks(_ id: UUID) -> [Pick] {
        var out: [Pick] = []
        for s in segments {
            out.append(.endpoint(id, attempt: s.attempt))
            if s.attempt > 0 { out.append(.restart(id, attempt: s.attempt)) }
        }
        for h in holes {
            out.append(h.known ? .backup(id, attempt: h.attempt, ordinal: h.ordinal) : .armed(id, attempt: h.attempt, ordinal: h.ordinal))
            if h.known, h.actionAt != nil { out.append(.observation(id, attempt: h.attempt, ordinal: h.ordinal)) }
        }
        for c in checks { out.append(.check(id, attempt: c.attempt)) }
        for c in checkSightings { out.append(.checkObservation(id, attempt: c.attempt)) }
        if emergency != nil { out.append(.emergency(id)) }
        return out
    }
}
