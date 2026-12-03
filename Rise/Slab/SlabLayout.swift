import SwiftUI

// Skycut: the screen is one slab of dark stone over the morning sky.
// Horizontal space is the week (Monday → Sunday), vertical space is the time of
// day, and the sky behind the stone is the real sky at each altitude, so every
// cut shows the light of its own hour.

/// Where things sit on the slab.
struct SlabLayout {
    let size: CGSize
    let safeTop: CGFloat
    let safeBottom: CGFloat
    /// Hour weights: waking hours get more room, hours with alarms open up further.
    private let cumulative: [Double]

    static let bezel: CGFloat = 58
    static let margin: CGFloat = 46

    init(size: CGSize, safeTop: CGFloat, safeBottom: CGFloat, alarmMinutes: [Int]) {
        self.size = size
        self.safeTop = safeTop
        self.safeBottom = safeBottom
        var weights = (0..<24).map { hour -> Double in
            switch hour {
            case 0..<4: 0.22
            case 4..<11: 1.5
            case 11..<18: 0.42
            default: 0.3
            }
        }
        for minute in alarmMinutes {
            let h = (minute / 60) % 24
            weights[h] += 1.1
            weights[(h + 1) % 24] += 0.35
        }
        var acc = [0.0]
        for w in weights { acc.append(acc.last! + w) }
        cumulative = acc.map { $0 / acc.last! }
    }

    var fieldLeft: CGFloat { Self.margin }
    var fieldRight: CGFloat { size.width - 14 }
    var fieldTop: CGFloat { safeTop + Self.bezel }
    var fieldBottom: CGFloat { size.height - safeBottom - 54 }
    var colWidth: CGFloat { (fieldRight - fieldLeft) / 7 }

    /// Left edge of a Monday-first day column.
    func x(day: Int) -> CGFloat { fieldLeft + CGFloat(day) * colWidth }
    func column(at x: CGFloat) -> Int { min(max(Int((x - fieldLeft) / colWidth), 0), 6) }

    func y(minute: Double) -> CGFloat {
        let m = min(max(minute, 0), 1440)
        let h = min(Int(m / 60), 23)
        let t = cumulative[h] + (cumulative[h + 1] - cumulative[h]) * (m - Double(h) * 60) / 60
        return fieldTop + CGFloat(t) * (fieldBottom - fieldTop)
    }

    func minute(at y: CGFloat) -> Double {
        let t = Double((y - fieldTop) / max(fieldBottom - fieldTop, 1))
        guard t > 0 else { return 0 }
        guard t < 1 else { return 1439 }
        let h = (cumulative.firstIndex { $0 > t } ?? 24) - 1
        let span = cumulative[h + 1] - cumulative[h]
        return Double(h) * 60 + (t - cumulative[h]) / max(span, 1e-6) * 60
    }

    /// Points per hour at a given hour, to decide which hour marks fit.
    func hourHeight(_ hour: Int) -> CGFloat {
        CGFloat(cumulative[hour + 1] - cumulative[hour]) * (fieldBottom - fieldTop)
    }
}

// MARK: - The sky behind the stone

enum Sky {
    private static func rgb(_ hex: UInt32) -> SIMD3<Double> {
        SIMD3(Double((hex >> 16) & 0xFF), Double((hex >> 8) & 0xFF), Double(hex & 0xFF)) / 255
    }

    /// The sky through the day, minute → colour.
    private static let stops: [(Double, SIMD3<Double>)] = [
        (0, rgb(0x05060F)), (240, rgb(0x0A0F2E)), (300, rgb(0x1B1D4D)), (345, rgb(0x4A3470)),
        (375, rgb(0xC8738A)), (405, rgb(0xF2A07E)), (430, rgb(0xFFC994)), (470, rgb(0xFFE2B4)),
        (540, rgb(0xE8EEE6)), (600, rgb(0xB9D6EC)), (720, rgb(0x8EC0E6)), (960, rgb(0x9CC4E0)),
        (1050, rgb(0xF2A65E)), (1110, rgb(0xB0507A)), (1170, rgb(0x3A2A5E)), (1260, rgb(0x10143A)), (1440, rgb(0x05060F)),
    ]

    static func rgbAt(_ minute: Double) -> SIMD3<Double> {
        let m = min(max(minute, 0), 1440)
        let i = (stops.firstIndex { $0.0 > m } ?? stops.count) - 1
        guard i + 1 < stops.count else { return stops.last!.1 }
        let (m0, c0) = stops[max(i, 0)], (m1, c1) = stops[i + 1]
        let t = (m - m0) / max(m1 - m0, 1)
        return c0 + (c1 - c0) * t
    }

    static func color(_ minute: Double, brightness: Double = 1) -> Color {
        let c = rgbAt(minute) * brightness
        return Color(red: c.x, green: c.y, blue: c.z)
    }

    /// A vertical gradient whose colour at each altitude is the sky at that time.
    static func gradient(_ layout: SlabLayout, brightness: Double = 1) -> Gradient {
        let height = max(layout.size.height, 1)
        var result: [Gradient.Stop] = [.init(color: color(0, brightness: brightness), location: 0)]
        for m in stride(from: 0.0, through: 1440, by: 20) {
            result.append(.init(color: color(m, brightness: brightness), location: layout.y(minute: m) / height))
        }
        result.append(.init(color: color(1440, brightness: brightness), location: 1))
        return Gradient(stops: result)
    }
}

// MARK: - Cuts

/// An alarm as it is cut into the stone.
struct Cut: Identifiable {
    enum Shape { case span, puncture, borehole }

    let config: AlarmConfig
    var id: UUID { config.id }
    var shape: Shape
    /// Contiguous Monday-first day ranges the slit crosses.
    var segments: [ClosedRange<Int>]
    /// Centre line of the slit.
    var y: CGFloat
    /// The day this cut rings next, if it is the next alarm overall.
    var nextDay: Int?
    var live: WakeSession?
    var check: WakeSession?

    static let slitHeight: CGFloat = 22

    var open: Bool { config.enabled }

    func rects(_ layout: SlabLayout) -> [CGRect] {
        let h = Self.slitHeight
        switch shape {
        case .borehole:
            let d: CGFloat = 20
            let x = layout.x(day: segments[0].lowerBound) + layout.colWidth / 2
            return [CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)]
        case .puncture:
            let x = layout.x(day: segments[0].lowerBound)
            return [CGRect(x: x + 6, y: y - h / 2, width: layout.colWidth - 12, height: h)]
        case .span:
            return segments.map { r in
                let x0 = layout.x(day: r.lowerBound) + 5
                let x1 = layout.x(day: r.upperBound) + layout.colWidth - 5
                return CGRect(x: x0, y: y - h / 2, width: x1 - x0, height: h)
            }
        }
    }

    /// The whole band the cut owns (numerals above, fractures below), for touches.
    func hitRect(_ layout: SlabLayout) -> CGRect {
        let r = rects(layout).reduce(CGRect.null) { $0.union($1) }
        return r.insetBy(dx: -6, dy: -8).union(CGRect(x: r.minX, y: r.minY - 40, width: max(r.width, 110), height: 40))
    }
}

extension Array where Element == Int {
    /// [0,1,2,4] → [0...2, 4...4]
    var contiguousRanges: [ClosedRange<Int>] {
        var out: [ClosedRange<Int>] = []
        for v in sorted() {
            if let last = out.last, last.upperBound + 1 == v { out[out.count - 1] = last.lowerBound...v } else { out.append(v...v) }
        }
        return out
    }
}

enum SlabCuts {
    static let gap: CGFloat = 84

    /// Lays out every alarm: by time, nudged apart where two would collide on a shared day.
    @MainActor
    static func make(_ store: AlarmStore, layout: SlabLayout, now: Date) -> [Cut] {
        let calendar = Calendar.current
        let live = Dictionary(store.activeSessions(now: now).map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        let checks = Dictionary(store.pendingChecks(now: now).map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a })
        let next = store.configs
            .filter(\.enabled)
            .compactMap { c in WakePlanner.nextOccurrence(of: c, after: now).map { (c.id, $0) } }
            .min { $0.1 < $1.1 }

        var placed: [Cut] = []
        for config in store.configs.sorted(by: { ($0.hour * 60 + $0.minute) < ($1.hour * 60 + $1.minute) }) {
            var shape = Cut.Shape.span
            var days = config.weekdays.map { $0.mondayFirstIndex }
            if days.isEmpty {
                shape = config.isQuick ? .borehole : .puncture
                let when = config.oneShotDate ?? WakePlanner.nextDate(hour: config.hour, minute: config.minute, after: now) ?? now
                days = [Weekday(rawValue: calendar.component(.weekday, from: when))?.mondayFirstIndex ?? 0]
            }
            var y = layout.y(minute: Double(config.hour * 60 + config.minute))
            let mine = Set(days)
            // Keep clear of anything above that shares a day.
            for other in placed where !mine.isDisjoint(with: Set(other.segments.flatMap { Array($0) })) {
                if y < other.y + gap { y = other.y + gap }
            }
            var nextDay: Int?
            if let next, next.0 == config.id,
               let wd = Weekday(rawValue: calendar.component(.weekday, from: next.1)) {
                nextDay = wd.mondayFirstIndex
            }
            placed.append(Cut(config: config, shape: shape, segments: days.contiguousRanges, y: y,
                              nextDay: nextDay, live: live[config.id], check: checks[config.id]))
        }
        return placed
    }
}
