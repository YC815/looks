import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// 快速點一下：N 指同時按下、一起放開、中間沒移動。按住或拖動不算。
final class QuickTapRecognizer: UIGestureRecognizer {
    let fingers: Int
    private var startTime: TimeInterval = 0
    private var startPoints: [UITouch: CGPoint] = [:]
    private var peak = 0
    private var broken = false

    init(fingers: Int, target: Any?, action: Selector?) {
        self.fingers = fingers
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func reset() {
        startPoints = [:]; peak = 0; broken = false; startTime = 0
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if startPoints.isEmpty { startTime = event.timestamp }
        for t in touches { startPoints[t] = t.location(in: nil) }
        peak = max(peak, startPoints.count)
        if peak > fingers { broken = true }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        for t in touches {
            guard let s = startPoints[t] else { continue }
            let p = t.location(in: nil)
            if hypot(p.x - s.x, p.y - s.y) > 12 { broken = true }
        }
        if broken { state = .failed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let allUp = (event.allTouches ?? []).allSatisfy { $0.phase == .ended || $0.phase == .cancelled }
        guard allUp else { return }
        if !broken, peak == fingers, event.timestamp - startTime < 0.3 { state = .recognized } else { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
}

/// 把「兩指點一下復原、三指點一下重做」裝在整個視窗上，不吃掉原本的觸控。
struct MultiTapHost: UIViewRepresentable {
    var onUndo: () -> Void
    var onRedo: () -> Void

    func makeUIView(context: Context) -> HostView {
        let v = HostView()
        v.isUserInteractionEnabled = false
        v.coordinator = context.coordinator
        return v
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        context.coordinator.onUndo = onUndo
        context.coordinator.onRedo = onRedo
    }

    func makeCoordinator() -> Coordinator { Coordinator(onUndo: onUndo, onRedo: onRedo) }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { coordinator?.attach(to: window) } else { coordinator?.detach() }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onUndo: () -> Void
        var onRedo: () -> Void
        private var recognizers: [UIGestureRecognizer] = []
        private weak var window: UIWindow?

        init(onUndo: @escaping () -> Void, onRedo: @escaping () -> Void) {
            self.onUndo = onUndo; self.onRedo = onRedo
        }

        func attach(to window: UIWindow) {
            guard recognizers.isEmpty else { return }
            self.window = window
            let two = QuickTapRecognizer(fingers: 2, target: self, action: #selector(undo))
            let three = QuickTapRecognizer(fingers: 3, target: self, action: #selector(redo))
            for r in [two, three] { r.delegate = self; window.addGestureRecognizer(r); recognizers.append(r) }
        }

        func detach() {
            for r in recognizers { window?.removeGestureRecognizer(r) }
            recognizers = []
        }

        @objc private func undo() { onUndo() }
        @objc private func redo() { onRedo() }

        nonisolated func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
