import Foundation

/// The continuous cylindrical 24-hour time manifold (§4 Chamber Layout, §7.3).
///
/// Time `t` (minutes, cyclic over 0..<1440) maps to a linear floor coordinate
/// `F(t)` through a C¹ density `f(t) = F'(t)`: a low base density (empty hours
/// compress into fine micro-grooves) plus a Gaussian optical-lens kernel centred
/// on every alarm (occupied clusters dilate apart) plus an optional high-gain
/// vernier kernel under a slow thumb (×12 over a 10-minute slice). Prisms, floor
/// graduations and projected numerals are all placed through this one function,
/// so they cannot drift apart.
struct CausticTimeManifold: Equatable {
    static let day = 1440.0

    var anchors: [Double]
    /// Vernier loupe: centre minute and gain (1 = off, 12 = full magnification).
    var loupe: (minute: Double, gain: Double)? = nil

    var base = 0.42        // pt per minute in an empty hour (≈25 pt/h)
    var lensAmplitude = 2.6 // extra pt per minute at an alarm
    var lensSigma = 20.0    // minutes
    var loupeHalfWidth = 5.0 // minutes each side of the loupe centre

    private(set) var table: [Double] = []

    init(anchors: [Double], loupe: (minute: Double, gain: Double)? = nil) {
        self.anchors = anchors
        self.loupe = loupe
        rebuild()
    }

    static func == (a: CausticTimeManifold, b: CausticTimeManifold) -> Bool {
        a.anchors == b.anchors && a.loupe?.minute == b.loupe?.minute && a.loupe?.gain == b.loupe?.gain
    }

    /// Signed cyclic distance b − a in minutes, in −720 ..< 720.
    /// Vernier loupe gain: at least 12×, and enough that every minute inside
    /// the loupe is ≥ 14 pt apart even in an empty (compressed) stretch.
    /// `density` is the un-magnified density at the loupe centre; the loupe's
    /// soft edge (`loupeHalfWidth`, 0.9 min falloff) is compensated so every
    /// minute within ±3 of the centre is at least `minSpacing` apart. (A wider gain only spends
    /// ≈ minSpacing × 10 pt of drum, so no upper cap is needed in practice.)
    static func loupeGain(density: Double, scale: Double, minSpacing: Double = 14, halfWidth: Double = 5) -> Double {
        // Weakest lens weight anywhere in the ±3 minutes the loupe reads out.
        let w0 = 1 / (1 + exp((3 - halfWidth) / 0.9))
        let needed = (minSpacing / max(density * scale, 1e-3) - 1) / w0 + 1
        return min(2000, max(12, needed))
    }

    static func cyclic(_ a: Double, _ b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: day)
        if d >= day / 2 { d -= day }
        if d < -day / 2 { d += day }
        return d
    }

    static func wrap(_ t: Double) -> Double {
        let r = t.truncatingRemainder(dividingBy: day)
        return r < 0 ? r + day : r
    }

    /// f(t): floor length per minute.
    func density(_ t: Double) -> Double {
        var d = base
        for a in anchors {
            let x = Self.cyclic(a, t) / lensSigma
            d += lensAmplitude * exp(-0.5 * x * x)
        }
        if let loupe, loupe.gain > 1 {
            // Smooth flat-topped window: ×gain inside ±halfWidth, C¹ shoulders.
            let x = abs(Self.cyclic(loupe.minute, t))
            let w = 1.0 / (1.0 + exp((x - loupeHalfWidth) / 0.9))
            d *= 1 + (loupe.gain - 1) * w
        }
        return d
    }

    private mutating func rebuild() {
        // Trapezoid integration at quarter-minute resolution, sampled per minute.
        var t: [Double] = [0]
        t.reserveCapacity(1441)
        var acc = 0.0
        for m in 0..<1440 {
            let a = Double(m)
            let f0 = density(a), f1 = density(a + 0.25), f2 = density(a + 0.5), f3 = density(a + 0.75), f4 = density(a + 1)
            acc += 0.25 * (0.5 * f0 + f1 + f2 + f3 + 0.5 * f4)
            t.append(acc)
        }
        table = t
    }

    /// Total length of the 24-hour floor.
    var length: Double { table.last ?? 0 }

    /// F(t), cumulative floor coordinate in 0 ..< length.
    func position(_ minute: Double) -> Double {
        let t = Self.wrap(minute)
        let i = Int(t)
        let frac = t - Double(i)
        let a = table[i], b = table[min(i + 1, 1440)]
        return a + (b - a) * frac
    }

    /// F⁻¹: the minute at a floor coordinate (wrapped).
    func minute(at position: Double) -> Double {
        let L = length
        guard L > 0 else { return 0 }
        var p = position.truncatingRemainder(dividingBy: L)
        if p < 0 { p += L }
        var lo = 0, hi = 1440
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if table[mid] <= p { lo = mid } else { hi = mid }
        }
        let a = table[lo], b = table[hi]
        return Double(lo) + (b > a ? (p - a) / (b - a) : 0)
    }

    /// Signed floor distance from `scroll` to `minute`, wrapped to −L/2 ..< L/2.
    func offset(of minute: Double, from scroll: Double) -> Double {
        let L = length
        var d = position(minute) - position(scroll)
        if d >= L / 2 { d -= L }
        if d < -L / 2 { d += L }
        return d
    }

    /// The gentle barrel of the cylinder: a linear floor offset becomes a
    /// visible offset and a depth (negative = receding) on a radius-`r` drum.
    static func barrel(_ linear: Double, radius r: Double) -> (y: Double, z: Double, facing: Double) {
        let phi = linear / r
        let clamped = max(-.pi / 2, min(.pi / 2, phi))
        return (r * sin(clamped), -r * (1 - cos(clamped)), cos(clamped))
    }
}

/// Lays out prisms that share the exact same minute (§4): spans that don't
/// overlap sit side by side on the same meridian; overlapping spans nest into
/// parallel rows with a 1 mm optical separation so neither obscures the other.
enum CausticNesting {
    struct Slot: Equatable { var row: Int }

    /// `spans`: per alarm, its Monday-first string range (lo...hi).
    static func rows(for spans: [ClosedRange<Int>]) -> [Int] {
        var rows: [[ClosedRange<Int>]] = []
        var result: [Int] = []
        for span in spans {
            if let r = rows.firstIndex(where: { row in row.allSatisfy { !$0.overlaps(span) } }) {
                rows[r].append(span)
                result.append(r)
            } else {
                rows.append([span])
                result.append(rows.count - 1)
            }
        }
        return result
    }
}
