import CoreImage

enum BasicStage {
    /// 骨架：只實作 exposure（EV）與 saturation（0 為中性）。
    static func apply(_ image: CIImage, _ basic: BasicAdjustments) -> CIImage {
        var result = image
        if basic.exposure != 0 {
            result = result.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: basic.exposure])
        }
        if basic.saturation != 0 {
            result = result.applyingFilter("CIColorControls",
                                           parameters: [kCIInputSaturationKey: 1 + basic.saturation])
        }
        return result
    }
}
