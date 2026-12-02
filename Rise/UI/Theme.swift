import SwiftUI
import UIKit

extension Color {
    /// A color that resolves per light/dark trait, from 0xRRGGBB values.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

/// "Reedglass" palette: a quiet mineral canvas, warm bone ink, one ember light
/// behind fluted glass, and a dawn-sage clarity for "done".
enum Palette {
    /// Screen background (alabaster / obsidian).
    static let desk = Color(light: 0xF3F1EC, dark: 0x09090A)
    /// Card surface.
    static let paper = Color(light: 0xFFFFFF, dark: 0x141416)
    /// Secondary pill, field fill, inactive control.
    static let raised = Color(light: 0xEAE7E0, dark: 0x1E1E22)
    static let ink = Color(light: 0x151517, dark: 0xF2EFE9)
    static let pencil = Color(light: 0x5B5954, dark: 0x9E9A92)
    static let tertiary = Color(light: 0x8A867E, dark: 0x66635D)
    /// Hairline borders.
    static let rule = Color(light: 0xDFDCD5, dark: 0x26262B)
    /// Unlit marks, inactive segments.
    static let faint = Color(light: 0xD8D4CB, dark: 0x2E2E33)
    /// Ember: the one warm light.
    static let signal = Color(light: 0xD9531E, dark: 0xF07840)
    /// Ember for small text: darker on white so it clears 4.5:1.
    static let signalText = Color(light: 0xB0410F, dark: 0xF07840)
    /// Text on an ember fill.
    static let onSignal = Color(light: 0x121214, dark: 0x121214)
    static let emberGlow = Color(light: 0xF5A66B, dark: 0xC96832)
    static let emberDeep = Color(light: 0x8C2D0F, dark: 0x4A1C0A)
    static let error = Color(light: 0xB82E2E, dark: 0xE05A52)
    /// Clarity: cleared, passed, all clear.
    static let ok = Color(light: 0x2A7B56, dark: 0x5CB88A)
    static let okDeep = Color(light: 0x184732, dark: 0x1E3D2E)
    static let warn = Color(light: 0x9A5A00, dark: 0xE5A038)
    /// Darkroom (missions): true black, warm bone ink, never pure white.
    static let night = Color.black
    static let key = Color(white: 0.075)
    static let keyPressed = Color(white: 0.14)
    static let keyRule = Color(red: 0x24 / 255, green: 0x24 / 255, blue: 0x28 / 255)
    static let bone = Color(red: 0xEA / 255, green: 0xE4 / 255, blue: 0xDA / 255)
}

extension Font {
    /// Printed times and quantities on the tickets.
    static let printed = Font.system(.footnote, design: .monospaced).weight(.medium)
    /// Small uppercase stamps ("NEXT", "BACKUPS").
    static let stamp = Font.system(.caption2, design: .monospaced).weight(.semibold)

    static func clock(_ size: CGFloat) -> Font {
        .system(size: size, weight: .semibold).monospacedDigit()
    }

    /// "NEXT · TOMORROW": small uppercase telemetry.
    static let eyebrow = Font.system(.caption, design: .monospaced).weight(.semibold)
}

/// An uppercase monospaced eyebrow label.
struct Stamp: View {
    let text: String
    var color: Color = Palette.pencil

    init(_ text: String, color: Color = Palette.pencil) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased())
            .font(.stamp)
            .tracking(1.2)
            .foregroundStyle(color)
    }
}

extension MissionKind {
    var chipTitle: String {
        switch self {
        case .none: "Hold"
        case .math: "Math"
        case .shake: "Shake"
        case .scan: "Scan"
        case .memory: "Memory"
        case .typing: "Typing"
        case .walk: "Walk"
        case .order: "Order"
        case .photo: "Photo"
        }
    }

    /// What the mission is, in two or three words (the amount depends on difficulty).
    var chipDetail: String {
        switch self {
        case .none: "Long press"
        case .math: "Sums"
        case .shake: "Shake it"
        case .scan: "Your code"
        case .memory: "Pattern"
        case .typing: "Copy text"
        case .walk: "Steps"
        case .order: "1, 2, 3…"
        case .photo: "Your spot"
        }
    }

    var resumeTitle: String {
        switch self {
        case .none: "I'm up"
        case .math: "Resume math"
        case .shake: "Resume shaking"
        case .scan: "Resume scanning"
        case .memory: "Resume memory"
        case .typing: "Resume typing"
        case .walk: "Resume walking"
        case .order: "Resume tapping"
        case .photo: "Resume photo"
        }
    }

    var actionTitle: String {
        switch self {
        case .none: "I'm up"
        case .math: "Start math"
        case .shake: "Start shaking"
        case .scan: "Go scan"
        case .memory: "Start memory"
        case .typing: "Start typing"
        case .walk: "Start walking"
        case .order: "Start tapping"
        case .photo: "Take the photo"
        }
    }
}

extension AlarmConfig {
    /// "Math → Walk" for a chain, "Math" for one mission.
    var missionSummary: String {
        missionSteps.map(\.kind.chipTitle).joined(separator: " → ")
    }

    /// Marks to print on the backup strip (an open-ended chain shows a fading run).
    var stripCount: Int { backupsUntilDone ? 12 : backupCount }

    /// "10 backups, every minute" / "Backups every minute until done"
    var stripSpec: String {
        let every = backupIntervalMinutes == 1 ? "every minute" : "every \(backupIntervalMinutes) min"
        if backupsUntilDone { return "Backups \(every) until done" }
        if backupCount == 0 { return "No backups" }
        return "\(backupCount) backup\(backupCount == 1 ? "" : "s"), \(every)"
    }

    /// "07:00 → 07:10", or "07:00 → until done"
    var stripRange: String {
        if backupsUntilDone { return "\(timeText) → until done" }
        guard backupCount > 0 else { return timeText }
        return "\(timeText) → \(stripEnd)"
    }

    /// When the last backup rings: "07:10", or "until done".
    var stripEnd: String {
        if backupsUntilDone { return "until done" }
        let last = (hour * 60 + minute + backupCount * backupIntervalMinutes) % (24 * 60)
        return String(format: "%02d:%02d", last / 60, last % 60)
    }

    /// "10 × 1 min → 07:10", "∞ × 1 min", "No backups"
    var stripShort: String {
        if backupsUntilDone { return "Until done · \(backupIntervalMinutes) min" }
        if backupCount == 0 { return "No backups" }
        return "\(backupCount) × \(backupIntervalMinutes) min → \(stripEnd)"
    }

    var stripAccessibility: String {
        let every = "one every \(backupIntervalMinutes) minute\(backupIntervalMinutes == 1 ? "" : "s")"
        if backupsUntilDone { return "Main alarm, then backups \(every) until the mission is done" }
        return backupCount == 0
            ? "Main alarm only"
            : "Main alarm, then \(backupCount) backups, \(every), until \(stripEnd)"
    }
}

/// "in 16 h 27 min", computed when the view renders (no ticking).
func untilText(_ date: Date, now: Date = .now) -> String {
    let minutes = max(Int(date.timeIntervalSince(now) / 60), 0)
    if minutes < 1 { return "in under a minute" }
    if minutes < 60 { return "in \(minutes) min" }
    let h = minutes / 60, m = minutes % 60
    if h >= 48 { return "in \(h / 24) days" }
    return m == 0 ? "in \(h) h" : "in \(h) h \(m) min"
}

/// "TODAY", "TOMORROW", or a weekday, for a ring date.
func dayStamp(_ date: Date, now: Date = .now) -> String {
    let calendar = Calendar.current
    if calendar.isDate(date, inSameDayAs: now) { return "Today" }
    if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
        return "Tomorrow"
    }
    return date.formatted(.dateTime.weekday(.wide))
}
