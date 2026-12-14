import CoreImage
import CoreGraphics

/// 階段順序固定：correction → baseLUT → basic → curves → mixer → grading → masks → texture → application → delta。
/// 逐像素階段合併成查色表（見 `RenderPlan`）；空間性階段（逆光救前景、亮部／陰影、遮罩、質感）各自處理。
public struct Renderer: Sendable {
    /// 查色表邊長。預覽 33；存檔可調高。
    public var lutSize: Int
    /// 低頻欄位（引導濾波、統計）的取樣長邊。預設 512；拖動中的預覽可降低。
    public var fieldEdge: Int
    /// 草稿渲染：質感階段的上游欄位沿用快取裡最近一次完整品質的結果（見 `StageContext.upstreamField`）。
    public var reuseExactFields: Bool

    public init(lutSize: Int = 33, fieldEdge: Int = 512, reuseExactFields: Bool = false) {
        self.reuseExactFields = reuseExactFields
        self.lutSize = min(max(lutSize, 2), 128)
        self.fieldEdge = min(max(fieldEdge, 64), 1024)
    }

    /// 工作色域：extended linear Display P3。
    public static var workingColorSpace: CGColorSpace {
        CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
    }

    public static func makeContext() -> CIContext {
        CIContext(options: [
            .workingColorSpace: workingColorSpace,
            .workingFormat: CIFormat.RGBAh,
        ])
    }

    public func render(_ input: CIImage, correction: Correction, look: Look,
                       application: LookApplication, delta: PhotoDelta?,
                       masks: MaskSet = .none, cache: RenderCache? = nil) -> CIImage {
        let plan = RenderPlan(correction: correction, look: look, application: application, delta: delta)
        var image = input
        var ctx = StageContext(lutSize: lutSize, fieldEdge: fieldEdge, cache: cache, reuseExactFields: reuseExactFields)
        for step in plan.steps {
            PerfProbe.measure(step.label) {
            switch step {
            case .pixel(let ops):
                image = ColorCubeBaker.apply(image, size: lutSize, name: ops.map(\.key).joined(separator: ","), ctx: ctx,
                                             RenderPlan.fused(ops))
            case .rescue(let amount):
                image = CorrectionStage.rescue(image, amount: amount, masks: masks, ctx: ctx)
            case .shadowsHighlights(let highlights, let shadows):
                image = BasicStage.shadowsHighlights(image, highlights: highlights, shadows: shadows, ctx: ctx)
            case .masks(let adjustments):
                image = MaskStage.apply(image, adjustments, masks: masks, ctx: ctx)
            case .texture(let texture):
                image = TextureStage.apply(image, texture, ctx: ctx)
            }
            }
            ctx.key += "/" + step.key
        }
        if case .pixel? = plan.steps.last {} else {
            // 空間性階段（清晰度、柔光顆粒等）可能留下負值；輸出不允許。
            image = image.applyingFilter("CIColorClamp", parameters: [
                "inputMinComponents": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputMaxComponents": CIVector(x: 1000, y: 1000, z: 1000, w: 1),
            ])
        }
        return image.cropped(to: input.extent).settingProperties(input.properties)
    }
}
