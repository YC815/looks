import CoreImage
import simd
import Foundation

enum MaskStage {
    static func apply(_ image: CIImage, _ adjustments: [MaskAdjustment], masks: MaskSet, ctx: StageContext) -> CIImage {
        var result = image
        for m in adjustments {
            guard let op = PixelOps.local(m),
                  let alpha = alphaMask(for: m, extent: image.extent, masks: masks) else { continue }
            let adjusted = ColorCubeBaker.apply(result, size: ctx.lutSize, name: "mask\(m)", ctx: ctx, op)
            result = MaskSampling.blend(adjusted, over: result, alpha: alpha)
        }
        return result
    }

    /// 自動遮罩缺資料時回傳 nil（該調整略過）。
    static func alphaMask(for m: MaskAdjustment, extent: CGRect, masks: MaskSet) -> CIImage? {
        switch m.kind {
        case .subject: return masks.subject.map { MaskSampling.alphaMask(from: $0, extent: extent) }
        case .background: return masks.subject.map { MaskSampling.alphaMask(from: $0, extent: extent, inverted: true) }
        case .sky: return masks.sky.map { MaskSampling.alphaMask(from: $0, extent: extent) }
        case .linear, .radial: return GeometryMask.alpha(m, extent: extent)
        }
    }
}

/// 線性、放射遮罩：在小格網上算好再放大，邊緣平滑。
enum GeometryMask {
    static let gridEdge = 256

    static func alpha(_ m: MaskAdjustment, extent: CGRect) -> CIImage {
        let (w, h) = gridSize(extent)
        let values = field(m, width: w, height: h, extent: extent)
        return LowRes(width: w, height: h, pixels: [], extent: extent).alphaImage(values)
    }

    static func gridSize(_ extent: CGRect) -> (Int, Int) {
        let s = Double(gridEdge) / Double(max(extent.width, extent.height))
        return (max(2, Int((extent.width * s).rounded())), max(2, Int((extent.height * s).rounded())))
    }

    static func field(_ m: MaskAdjustment, width w: Int, height h: Int, extent: CGRect) -> [Float] {
        let W = Float(extent.width), H = Float(extent.height)
        let theta = Float(m.angle) * .pi / 180
        let dir = SIMD2<Float>(cosf(theta), sinf(theta))
        let center = SIMD2<Float>(Float(m.centerX) * W, Float(m.centerY) * H)
        let feather = Float(min(max(m.feather, 0), 1))
        var out = [Float](repeating: 0, count: w * h)
        for j in 0..<h {
            for i in 0..<w {
                let p = SIMD2<Float>((Float(i) + 0.5) / Float(w) * W, (1 - (Float(j) + 0.5) / Float(h)) * H) - center
                out[j * w + i] = m.kind == .linear
                    ? linear(p, dir: dir, feather: feather, diagonal: hypotf(W, H))
                    : radial(p, dir: dir, feather: feather, rx: Float(m.radiusX) * W, ry: Float(m.radiusY) * H)
            }
        }
        return out
    }

    private static func linear(_ p: SIMD2<Float>, dir: SIMD2<Float>, feather: Float, diagonal: Float) -> Float {
        let half = max(feather, 0.01) * 0.5 * diagonal
        return PipelineColor.smoothstep(-half, half, simd_dot(p, dir))
    }

    private static func radial(_ p: SIMD2<Float>, dir: SIMD2<Float>, feather: Float, rx: Float, ry: Float) -> Float {
        let u = simd_dot(p, dir), v = p.y * dir.x - p.x * dir.y
        let q = hypotf(u / max(rx, 1), v / max(ry, 1))
        return 1 - PipelineColor.smoothstep(1 - max(feather, 0.02), 1, q)
    }
}
