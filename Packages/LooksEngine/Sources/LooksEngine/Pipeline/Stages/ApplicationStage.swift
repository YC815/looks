import CoreImage

enum ApplicationStage {
    /// strength 在校正後原圖與調色結果之間混合；brightness 以 EV 套用；warmth 尚未實作。
    static func apply(base: CIImage, graded: CIImage, application: LookApplication,
                      delta: PhotoDelta?) -> CIImage {
        let extra = delta?.application ?? LookApplication(strength: 0, warmth: 0, brightness: 0)
        let strength = min(max(application.strength + extra.strength, 0), 1)
        let brightness = application.brightness + extra.brightness
        var result = graded
        if strength < 1 {
            result = base.applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: graded,
                kCIInputTimeKey: strength,
            ])
        }
        if brightness != 0 {
            result = result.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: brightness])
        }
        return result
    }
}
