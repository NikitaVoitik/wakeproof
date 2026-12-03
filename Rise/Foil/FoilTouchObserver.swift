import SwiftUI
import UIKit

/// Watches every touch in its window without taking part: each finished touch reports its glass
/// path and the contact radii UIKit measured (SwiftUI gestures give neither radius nor a reliable
/// path), so the waking contact can be pressed into the material exactly as it was made.
struct FoilTouchObserver: UIViewRepresentable {
    let onTouch: ([(CGPoint, CGFloat)]) -> Void

    func makeUIView(context: Context) -> Host {
        let v = Host()
        v.isUserInteractionEnabled = false
        v.onTouch = onTouch
        return v
    }

    func updateUIView(_ v: Host, context: Context) { v.onTouch = onTouch }

    static func dismantleUIView(_ v: Host, coordinator: ()) { v.detach() }

    final class Host: UIView {
        var onTouch: ([(CGPoint, CGFloat)]) -> Void = { _ in }
        private var recognizer: Passive?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            guard let window else { return }
            let r = Passive()
            r.onTouch = { [weak self] in self?.onTouch($0) }
            window.addGestureRecognizer(r)
            recognizer = r
        }

        func detach() {
            if let recognizer { recognizer.view?.removeGestureRecognizer(recognizer) }
            recognizer = nil
        }
    }

    /// Never recognizes, never cancels or delays anything: it only reads.
    final class Passive: UIGestureRecognizer, UIGestureRecognizerDelegate {
        var onTouch: ([(CGPoint, CGFloat)]) -> Void = { _ in }
        private var paths: [ObjectIdentifier: [(CGPoint, CGFloat)]] = [:]

        override init(target: Any? = nil, action: Selector? = nil) {
            super.init(target: target, action: action)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        private func record(_ touches: Set<UITouch>) {
            for t in touches {
                paths[ObjectIdentifier(t), default: []].append((t.location(in: nil), t.majorRadius))
            }
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { record(touches) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { record(touches) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            record(touches)
            for t in touches { if let p = paths.removeValue(forKey: ObjectIdentifier(t)) { onTouch(p) } }
            if paths.isEmpty { state = .failed }
        }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            for t in touches { paths[ObjectIdentifier(t)] = nil }
            if paths.isEmpty { state = .failed }
        }
        override func reset() { paths = [:] }
    }
}
