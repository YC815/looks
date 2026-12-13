import CoreImage
import Foundation

/// 分析用縮圖：線性 Display P3 浮點，第 0 列在上。
struct Thumbnail {
    let width: Int
    let height: Int
    var rgb: [Float]
    let image: CIImage

    var count: Int { width * height }

    static let linearP3 = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
    static let context = CIContext(options: [
        .workingColorSpace: linearP3, .outputColorSpace: linearP3, .cacheIntermediates: false,
    ])

    init?(_ source: CIImage, longEdge: Double) {
        let extent = source.extent
        guard extent.width >= 1, extent.height >= 1, extent.width.isFinite, extent.height.isFinite
        else { return nil }
        let scale = min(1, longEdge / max(extent.width, extent.height))
        var img = source.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        if scale < 1 {
            img = img.applyingFilter("CILanczosScaleTransform",
                                     parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        }
        let w = max(1, Int((extent.width * scale).rounded()))
        let h = max(1, Int((extent.height * scale).rounded()))
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        img = img.cropped(to: rect)
        var rgba = [Float](repeating: 0, count: w * h * 4)
        Self.context.render(img, toBitmap: &rgba, rowBytes: w * 16, bounds: rect,
                            format: .RGBAf, colorSpace: Self.linearP3)
        var rgb = [Float](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            rgb[i * 3] = max(0, rgba[i * 4])
            rgb[i * 3 + 1] = max(0, rgba[i * 4 + 1])
            rgb[i * 3 + 2] = max(0, rgba[i * 4 + 2])
        }
        self.width = w
        self.height = h
        self.rgb = rgb
        self.image = img
    }

    /// Vision 用的 8-bit Display P3 CGImage。
    func cgImage() -> CGImage? {
        Self.context.createCGImage(image, from: CGRect(x: 0, y: 0, width: width, height: height),
                                   format: .RGBA8, colorSpace: Self.displayP3)
    }
}

enum Color {
    /// 線性 Display P3 → 線性亮度 Y。
    @inline(__always) static func luma(_ r: Float, _ g: Float, _ b: Float) -> Float {
        0.2289746 * r + 0.6917385 * g + 0.0792869 * b
    }

    /// 線性 Display P3 → Oklab。
    static let toLMS: [Float] = {
        let xyz: [[Double]] = [[0.4865709, 0.2656677, 0.1982173],
                               [0.2289746, 0.6917385, 0.0792869],
                               [0.0000000, 0.0451134, 1.0439444]]
        let lms: [[Double]] = [[0.8189330101, 0.3618667424, -0.1288597137],
                               [0.0329845436, 0.9293118715, 0.0361456387],
                               [0.0482003018, 0.2643662691, 0.6338517070]]
        var out = [Float]()
        for i in 0..<3 {
            for j in 0..<3 {
                out.append(Float((0..<3).reduce(0.0) { $0 + lms[i][$1] * xyz[$1][j] }))
            }
        }
        return out
    }()

    @inline(__always) static func oklab(_ r: Float, _ g: Float, _ b: Float) -> (L: Float, a: Float, b: Float) {
        let m = toLMS
        let l = cbrt(max(0, m[0] * r + m[1] * g + m[2] * b))
        let mm = cbrt(max(0, m[3] * r + m[4] * g + m[5] * b))
        let s = cbrt(max(0, m[6] * r + m[7] * g + m[8] * b))
        return (0.2104542553 * l + 0.7936177850 * mm - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * mm + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * mm - 0.8086757660 * s)
    }

    /// sRGB 傳遞函數（P3 同一條曲線）。
    @inline(__always) static func encode(_ v: Double) -> Double {
        v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055
    }
}

/// 逐像素的 Oklab 與線性亮度，一次算好重複使用。
struct PixelStats {
    var L: [Float], a: [Float], b: [Float], chroma: [Float], luma: [Float]

    init(_ t: Thumbnail) {
        let n = t.count
        L = [Float](repeating: 0, count: n)
        a = L; b = L; chroma = L; luma = L
        for i in 0..<n {
            let r = t.rgb[i * 3], g = t.rgb[i * 3 + 1], bl = t.rgb[i * 3 + 2]
            let o = Color.oklab(r, g, bl)
            L[i] = o.L; a[i] = o.a; b[i] = o.b
            chroma[i] = (o.a * o.a + o.b * o.b).squareRoot()
            luma[i] = Color.luma(r, g, bl)
        }
    }
}

func percentile(_ values: [Float], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
    return Double(sorted[idx])
}

func percentile(_ values: [Double], _ p: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
    return sorted[idx]
}

func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}
