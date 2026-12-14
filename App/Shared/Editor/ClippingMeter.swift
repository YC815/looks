import CoreGraphics

/// 量一張預覽圖有多少比例是純白或純黑，用來判斷「這次拖動有沒有多出過曝／死黑」。
enum ClippingMeter {
    /// 縮小到長邊 128 再數，8 位元 254 以上算過曝、1 以下算死黑（與 `PipelineAnalysis.clippingOverlay` 的 0.995／0.005 相當）。
    static func fraction(_ image: CGImage) -> Double {
        let scale = min(1, 128 / Double(max(image.width, image.height)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        var clipped = 0
        for i in 0..<(w * h) {
            let r = px[i * 4], g = px[i * 4 + 1], b = px[i * 4 + 2]
            if max(r, g, b) >= 254 || max(r, g, b) <= 1 { clipped += 1 }
        }
        return Double(clipped) / Double(w * h)
    }

    /// 多出 0.5% 以上的畫面才提示：原本就有的太陽、黑輪胎不算。
    static func grewEnough(before: Double, after: Double) -> Bool {
        after - before >= 0.005
    }
}
