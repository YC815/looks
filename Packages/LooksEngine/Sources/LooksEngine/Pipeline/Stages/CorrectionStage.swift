import CoreImage

enum CorrectionStage {
    /// 骨架：只套用曝光；白平衡、黑白點、前景救援尚未實作。
    static func apply(_ image: CIImage, _ correction: Correction) -> CIImage {
        let step = correction.exposure
        guard step.isEnabled, step.value != 0 else { return image }
        return image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: step.value])
    }
}
