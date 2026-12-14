import CoreImage
import Foundation

/// 低解析度的 CPU 欄位：引導濾波、統計都在這裡算，再放大回 CIImage。
struct LowRes: Sendable {
    typealias RGB = PipelineColor.RGB
    var width: Int
    var height: Int
    /// 線性 P3，第 0 列在畫面最上方（和 CIImage 的位元圖一致）。
    var pixels: [SIMD4<Float>]
    var extent: CGRect

    static let context: CIContext = Renderer.makeContext()
    static let maxEdge = 512

    /// 把 `image` 縮到長邊不超過 `maxEdge` 後讀成浮點像素。
    static func sample(_ image: CIImage, maxEdge: Int = LowRes.maxEdge) -> LowRes {
        PerfProbe.measure("lowres") { sampleUnmeasured(image, maxEdge: maxEdge) }
    }

    private static func sampleUnmeasured(_ image: CIImage, maxEdge: Int) -> LowRes {
        let e = image.extent
        let scale = min(1, Double(maxEdge) / Double(max(e.width, e.height)))
        let w = max(1, Int((e.width * scale).rounded()))
        let h = max(1, Int((e.height * scale).rounded()))
        var scaled = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        if scale < 1 && maxEdge < 400 {
            // 拖動中的小欄位：欄位本來就是低頻，用便宜的縮法（雙線性）取代 Lanczos。
            scaled = scaled.transformed(by: CGAffineTransform(scaleX: Double(w) / e.width, y: Double(h) / e.height))
        } else if scale < 1 {
            scaled = scaled.applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: Double(h) / e.height,
                kCIInputAspectRatioKey: (Double(w) / e.width) / (Double(h) / e.height),
            ])
        }
        var px = [SIMD4<Float>](repeating: .zero, count: w * h)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        px.withUnsafeMutableBytes {
            context.render(scaled.cropped(to: bounds), toBitmap: $0.baseAddress!, rowBytes: w * 16,
                           bounds: bounds, format: .RGBAf, colorSpace: Renderer.workingColorSpace)
        }
        return LowRes(width: w, height: h, pixels: px, extent: e)
    }

    /// 某通道的取樣陣列。
    func channel(_ k: Int) -> [Float] { pixels.map { $0[k] } }

    /// 把單通道（或四通道）資料放大成涵蓋 `extent` 的 CIImage（雙線性，邊緣延伸）。
    static func image(width w: Int, height h: Int, pixels: [SIMD4<Float>], extent: CGRect) -> CIImage {
        let data = pixels.withUnsafeBufferPointer { Data(buffer: $0) }
        let small = CIImage(bitmapData: data, bytesPerRow: w * 16, size: CGSize(width: w, height: h),
                            format: .RGBAf, colorSpace: nil)
        let t = CGAffineTransform(scaleX: extent.width / Double(w), y: extent.height / Double(h))
            .concatenating(CGAffineTransform(translationX: extent.minX, y: extent.minY))
        return small.clampedToExtent().transformed(by: t, highQualityDownsample: false)
            .cropped(to: extent)
    }

    /// 灰階權重圖（線性值 = 權重）。
    func grayImage(_ values: [Float]) -> CIImage {
        LowRes.image(width: width, height: height,
                     pixels: values.map { SIMD4($0, $0, $0, 1) }, extent: extent)
    }

    /// 只有 alpha 的遮罩（rgb = 0，alpha = 權重），給 CIBlendWithAlphaMask。
    func alphaImage(_ values: [Float]) -> CIImage {
        LowRes.image(width: width, height: height,
                     pixels: values.map { SIMD4(0, 0, 0, min(max($0, 0), 1)) }, extent: extent)
    }
}

// MARK: 濾波

enum Filters {
    /// 視窗在邊緣被截斷的平均。水平、垂直都是滑動視窗，逐列連續讀寫（垂直方向一次處理整列，不跳行）。
    static func box(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        let n = w * h
        var tmp = [Float](repeating: 0, count: n)
        var out = [Float](repeating: 0, count: n)
        a.withUnsafeBufferPointer { src in
            tmp.withUnsafeMutableBufferPointer { dst in
                for y in 0..<h {
                    let row = y * w
                    var sum = 0.0
                    for x in 0...min(r, w - 1) { sum += Double(src[row + x]) }
                    for x in 0..<w {
                        let lo = max(0, x - r), hi = min(w - 1, x + r)
                        dst[row + x] = Float(sum / Double(hi - lo + 1))
                        if x + r + 1 < w { sum += Double(src[row + x + r + 1]) }
                        if x - r >= 0 { sum -= Double(src[row + x - r]) }
                    }
                }
            }
        }
        var column = [Double](repeating: 0, count: w)
        tmp.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                column.withUnsafeMutableBufferPointer { col in
                    for y in 0...min(r, h - 1) { for x in 0..<w { col[x] += Double(src[y * w + x]) } }
                    for y in 0..<h {
                        let lo = max(0, y - r), hi = min(h - 1, y + r)
                        let inv = 1 / Double(hi - lo + 1)
                        for x in 0..<w { dst[y * w + x] = Float(col[x] * inv) }
                        if y + r + 1 < h { for x in 0..<w { col[x] += Double(src[(y + r + 1) * w + x]) } }
                        if y - r >= 0 { for x in 0..<w { col[x] -= Double(src[(y - r) * w + x]) } }
                    }
                }
            }
        }
        return out
    }

    /// 引導濾波（He et al.）。guide 與 src 同尺寸。
    static func guided(guide i: [Float], src p: [Float], _ w: Int, _ h: Int, radius r: Int, eps: Float) -> [Float] {
        PerfProbe.measure("guided") { guidedUnmeasured(guide: i, src: p, w, h, radius: r, eps: eps) }
    }

    private static func guidedUnmeasured(guide i: [Float], src p: [Float], _ w: Int, _ h: Int, radius r: Int, eps: Float) -> [Float] {
        let n = i.count
        let meanI = box(i, w, h, r), meanP = box(p, w, h, r)
        let corrI = box(zip(i, i).map(*), w, h, r)
        let corrIP = box(zip(i, p).map(*), w, h, r)
        var a = [Float](repeating: 0, count: n), b = [Float](repeating: 0, count: n)
        for k in 0..<n {
            let variance = corrI[k] - meanI[k] * meanI[k]
            let covariance = corrIP[k] - meanI[k] * meanP[k]
            a[k] = covariance / (variance + eps)
            b[k] = meanP[k] - a[k] * meanI[k]
        }
        let meanA = box(a, w, h, r), meanB = box(b, w, h, r)
        return (0..<n).map { meanA[$0] * i[$0] + meanB[$0] }
    }

    /// 方形最大值濾波。
    static func maximum(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        minimum(a.map { 1 - $0 }, w, h, r).map { 1 - $0 }
    }

    /// 方形最小值濾波（暗通道用）。
    static func minimum(_ a: [Float], _ w: Int, _ h: Int, _ r: Int) -> [Float] {
        func run(_ src: [Float], horizontal: Bool) -> [Float] {
            var out = src
            let lines = horizontal ? h : w, count = horizontal ? w : h
            for line in 0..<lines {
                for k in 0..<count {
                    var m = Float.greatestFiniteMagnitude
                    for d in max(0, k - r)...min(count - 1, k + r) {
                        m = min(m, horizontal ? src[line * w + d] : src[d * w + line])
                    }
                    out[horizontal ? line * w + k : k * w + line] = m
                }
            }
            return out
        }
        return run(run(a, horizontal: true), horizontal: false)
    }
}
