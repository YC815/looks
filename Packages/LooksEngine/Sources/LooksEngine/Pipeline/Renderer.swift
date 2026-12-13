import CoreImage
import CoreGraphics

/// 階段順序固定：correction → baseLUT → basic → curves → mixer → grading → masks → texture → application。
public struct Renderer: Sendable {
    public init() {}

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
                       application: LookApplication, delta: PhotoDelta?) -> CIImage {
        let corrected = CorrectionStage.apply(input, correction)
        var image = BaseLUTStage.apply(corrected, look.baseLUT)
        image = BasicStage.apply(image, look.basic)
        image = CurvesStage.apply(image, look.curves)
        image = MixerStage.apply(image, look.mixer)
        image = GradingStage.apply(image, look.grading)
        image = MaskStage.apply(image, look.masks)
        image = TextureStage.apply(image, look.texture)
        return ApplicationStage.apply(base: corrected, graded: image,
                                      application: application, delta: delta)
    }
}
