import SwiftUI

#if canImport(UIKit)
import UIKit

/// iOS 輸入層：UIKit 手勢，才能分辨一指與兩指按住。
struct CanvasInput: UIViewRepresentable {
    let state: PhotoCanvasState

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        let c = context.coordinator
        func add(_ g: UIGestureRecognizer) { g.delegate = c; v.addGestureRecognizer(g) }

        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.minimumNumberOfTouches = 1; pan.maximumNumberOfTouches = 2
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        single.require(toFail: double)
        let hold1 = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.hold(_:)))
        hold1.numberOfTouchesRequired = 1
        let hold2 = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.hold(_:)))
        hold2.numberOfTouchesRequired = 2
        for h in [hold1, hold2] { h.minimumPressDuration = 0.35; h.allowableMovement = 10_000 }
        [pinch, pan, double, single, hold1, hold2].forEach(add)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.state = state }
    func makeCoordinator() -> Coordinator { Coordinator(state: state) }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var state: PhotoCanvasState
        private var holdStart: CGPoint = .zero
        private var lastPan: CGPoint = .zero
        init(state: PhotoCanvasState) { self.state = state }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            switch g.state {
            case .began: state.pinchBegan(); fallthrough
            case .changed: state.pinchChanged(factor: g.scale, anchor: g.location(in: g.view))
            default: break
            }
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            let t = g.translation(in: g.view)
            if g.state == .began { lastPan = .zero }
            if g.state == .changed || g.state == .began {
                state.pan(by: CGSize(width: t.x - lastPan.x, height: t.y - lastPan.y))
                lastPan = t
            }
        }

        @objc func tap(_ g: UITapGestureRecognizer) { state.tap(at: g.location(in: g.view)) }
        @objc func doubleTap(_ g: UITapGestureRecognizer) { state.toggleZoom(at: g.location(in: g.view)) }

        @objc func hold(_ g: UILongPressGestureRecognizer) {
            let fingers = g.numberOfTouchesRequired
            let p = g.location(in: g.view)
            switch g.state {
            case .began: holdStart = p; state.onHoldBegan(fingers)
            case .changed: state.onHoldDrag(CGSize(width: p.x - holdStart.x, height: p.y - holdStart.y))
            case .ended, .cancelled, .failed: state.onHoldEnded(fingers)
            default: break
            }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            (g is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
                || (g is UIPanGestureRecognizer && other is UIPinchGestureRecognizer)
        }

        /// 沒放大時，一指拖動不平移。
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, pan.numberOfTouches < 2 else { return true }
            return state.scale > 1.01
        }
    }
}

#elseif canImport(AppKit)
import AppKit

/// macOS 輸入層：滑鼠與觸控板。按住 ⌥ 的按住視為「兩指」。
struct CanvasInput: NSViewRepresentable {
    let state: PhotoCanvasState
    func makeNSView(context: Context) -> InputView { InputView(state: state) }
    func updateNSView(_ nsView: InputView, context: Context) { nsView.state = state }

    final class InputView: NSView {
        var state: PhotoCanvasState
        private var downPoint: CGPoint = .zero
        private var holdTimer: Timer?
        private var holding = false
        private var holdFingers = 1
        private var moved = false
        private var singleTapWork: DispatchWorkItem?
        private var lastDrag: CGPoint = .zero

        init(state: PhotoCanvasState) { self.state = state; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        private func point(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero,
                                           options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self))
        }

        override func mouseMoved(with e: NSEvent) { state.hover(at: point(e)) }
        override func mouseExited(with e: NSEvent) { state.hover(at: nil) }

        override func mouseDown(with e: NSEvent) {
            downPoint = point(e); lastDrag = downPoint; moved = false; holding = false
            holdFingers = e.modifierFlags.contains(.option) ? 2 : 1
            holdTimer?.invalidate()
            holdTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.moved || self.state.scale <= 1.01 else { return }
                    self.holding = true
                    self.state.onHoldBegan(self.holdFingers)
                }
            }
        }

        override func mouseDragged(with e: NSEvent) {
            let p = point(e)
            if hypot(p.x - downPoint.x, p.y - downPoint.y) > 4 { moved = true }
            if moved, !holding, state.dragEngages {
                holdTimer?.invalidate()
                holding = true
                state.onHoldBegan(holdFingers)
            }
            if holding {
                state.onHoldDrag(CGSize(width: p.x - downPoint.x, height: p.y - downPoint.y))
            } else if moved && state.scale > 1.01 {
                holdTimer?.invalidate()
                state.pan(by: CGSize(width: p.x - lastDrag.x, height: p.y - lastDrag.y))
            }
            lastDrag = p
        }

        override func mouseUp(with e: NSEvent) {
            holdTimer?.invalidate()
            let p = point(e)
            if holding { holding = false; state.onHoldEnded(holdFingers); return }
            guard !moved else { return }
            if e.clickCount >= 2 {
                singleTapWork?.cancel()
                state.toggleZoom(at: p)
            } else {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated { self?.state.tap(at: p) }
                }
                singleTapWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
            }
        }

        override func magnify(with e: NSEvent) {
            state.zoom(by: 1 + e.magnification, anchor: point(e))
        }

        override func scrollWheel(with e: NSEvent) {
            state.pan(by: CGSize(width: e.scrollingDeltaX, height: e.scrollingDeltaY))
        }
    }
}
#endif
