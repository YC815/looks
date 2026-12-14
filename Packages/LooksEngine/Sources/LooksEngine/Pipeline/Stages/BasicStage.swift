import CoreImage
import Foundation

enum BasicStage {
    typealias RGB = PipelineColor.RGB

    /// 亮部／陰影：以引導濾波得到的低頻亮度當權重，產生逐像素增益圖再相乘，避免光暈。
    static func shadowsHighlights(_ image: CIImage, highlights: Double, shadows: Double, ctx: StageContext) -> CIImage {
        let low = ctx.sample(image)
        let w = low.width, h = low.height
        // 低頻亮度只取決於上游，改亮部／陰影的值時直接取快取。
        let base = ctx.cached("shbase") {
            let guide = low.pixels.map { cbrtf(max(PipelineColor.luminance(RGB($0.x, $0.y, $0.z)), 0)) }
            return Filters.guided(guide: guide, src: guide, w, h, radius: max(4, max(w, h) / 32), eps: 0.01)
        }
        let hi = Float(min(max(highlights, -1), 1)), sh = Float(min(max(shadows, -1), 1))
        let gains = base.map { b -> SIMD4<Float> in
            let wh = PipelineColor.smoothstep(0.45, 0.95, b)
            let ws = 1 - PipelineColor.smoothstep(0.05, 0.55, b)
            let g = exp2f(hi * wh + 1.5 * sh * ws)
            return SIMD4(g, g, g, 1)
        }
        let map = LowRes.image(width: w, height: h, pixels: gains, extent: low.extent)
        return image.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: map])
    }
}
