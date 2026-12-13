import SwiftUI

/// 縮放與平移狀態，以及手勢事件到回呼的轉換。兩個平台的輸入層共用。
@MainActor
@Observable
final class PhotoCanvasState {
    static let minScale: CGFloat = 1
    static let maxScale: CGFloat = 8

    var scale: CGFloat = 1
    var offset: CGSize = .zero
    var viewSize: CGSize = .zero
    var imageSize: CGSize = .zero

    /// 開著混色或線性／放射遮罩時，滑鼠一拖就直接調整，不必先按住 0.35 秒。
    var dragEngages = false
    var onTap: (CGPoint) -> Void = { _ in }
    var onHoldBegan: (_ fingers: Int) -> Void = { _ in }
    var onHoldEnded: (_ fingers: Int) -> Void = { _ in }
    var onHoldDrag: (CGSize) -> Void = { _ in }
    /// 游標在影像上移動（Mac）。座標 0...1、原點左上；移出影像為 nil。
    var onHover: (CGPoint?) -> Void = { _ in }

    private var pinchStart: (scale: CGFloat, offset: CGSize) = (1, .zero)

    /// 影像在視圖內「適合大小」的矩形（未縮放）。
    var fitRect: CGRect {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0 else { return .zero }
        let k = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let w = imageSize.width * k, h = imageSize.height * k
        return CGRect(x: (viewSize.width - w) / 2, y: (viewSize.height - h) / 2, width: w, height: h)
    }

    func pinchBegan() { pinchStart = (scale, offset) }

    /// factor 為自開始以來的累積倍率，anchor 為視圖座標。
    func pinchChanged(factor: CGFloat, anchor: CGPoint) {
        let s = min(max(pinchStart.scale * factor, Self.minScale), Self.maxScale)
        let r = s / pinchStart.scale
        let a = CGPoint(x: anchor.x - viewSize.width / 2, y: anchor.y - viewSize.height / 2)
        offset = clamped(CGSize(width: a.x * (1 - r) + pinchStart.offset.width * r,
                                height: a.y * (1 - r) + pinchStart.offset.height * r), scale: s)
        scale = s
    }

    func pan(by delta: CGSize) {
        offset = clamped(CGSize(width: offset.width + delta.width, height: offset.height + delta.height), scale: scale)
    }

    /// 以視圖座標縮放（Mac 滾輪用）。
    func zoom(by factor: CGFloat, anchor: CGPoint) {
        pinchBegan()
        pinchChanged(factor: factor, anchor: anchor)
    }

    func reset() {
        withAnimation(Tokens.Motion.spring) { scale = 1; offset = .zero }
    }

    func toggleZoom(at anchor: CGPoint) {
        if scale > 1.01 {
            reset()
        } else {
            withAnimation(Tokens.Motion.spring) {
                pinchBegan()
                pinchChanged(factor: 3, anchor: anchor)
            }
        }
    }

    /// 視圖座標換成影像 0...1 座標；在影像外回傳 nil。
    func normalized(_ viewPoint: CGPoint) -> CGPoint? {
        let fit = fitRect
        guard fit.width > 0 else { return nil }
        let cx = viewSize.width / 2, cy = viewSize.height / 2
        let ux = (viewPoint.x - cx - offset.width) / scale + cx
        let uy = (viewPoint.y - cy - offset.height) / scale + cy
        let n = CGPoint(x: (ux - fit.minX) / fit.width, y: (uy - fit.minY) / fit.height)
        return (0...1).contains(n.x) && (0...1).contains(n.y) ? n : nil
    }

    func tap(at viewPoint: CGPoint) {
        if let n = normalized(viewPoint) { onTap(n) }
    }

    func hover(at viewPoint: CGPoint?) {
        onHover(viewPoint.flatMap(normalized))
    }

    private func clamped(_ o: CGSize, scale s: CGFloat) -> CGSize {
        let fit = fitRect
        let maxX = max((fit.width * s - viewSize.width) / 2, 0)
        let maxY = max((fit.height * s - viewSize.height) / 2, 0)
        return CGSize(width: min(max(o.width, -maxX), maxX), height: min(max(o.height, -maxY), maxY))
    }
}
