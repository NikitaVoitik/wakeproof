import SwiftUI

/// Press and hold the sheet's engraved date line (face-on, one finger, still) to hand Rise over
/// to the other design (the Caustic Chamber), live. It only watches the sheet's touches: a drag
/// from the same line still turns the sheet over, and nothing else on the sheet changes.
@MainActor
final class FoilDesignHold {
    /// Deliberate, never a brush (well past the sheet's own 420 ms hold).
    static let hold: Duration = .milliseconds(1200)
    static let slop: CGFloat = 10

    private var finger: ObjectIdentifier?
    private var start: CGPoint = .zero
    private var timer: Task<Void, Never>?

    /// The date line's band (under "Thursday 3 December · turn over for history").
    static func band(_ sheet: FoilSheet) -> CGRect {
        CGRect(x: 0, y: sheet.header.dateY - 14, width: min(sheet.size.width * 0.75, 360), height: 28)
    }

    func observe(_ t: FoilTouch, sheet: FoilSheet) {
        switch t.phase {
        case .began:
            guard finger == nil else { cancel(); return }   // a second finger: not this gesture
            guard sheet.mode == .face, sheet.draft == nil, Self.band(sheet).contains(t.location) else { return }
            finger = t.id
            start = t.location
            timer = Task { [weak self] in
                try? await Task.sleep(for: Self.hold)
                guard let self, !Task.isCancelled, self.finger != nil else { return }
                self.cancel()
                FoilHaptics.commit()
                RiseDesignSetting.shared.set(.caustic)
            }
        case .moved:
            guard t.id == finger else { return }
            if hypot(t.location.x - start.x, t.location.y - start.y) > Self.slop { cancel() }
        case .ended, .cancelled:
            if t.id == finger { cancel() }
        }
    }

    private func cancel() {
        timer?.cancel()
        timer = nil
        finger = nil
    }
}
