import CoreImage

enum MaskStage {
    /// pass-through。
    static func apply(_ image: CIImage, _ masks: [MaskAdjustment]) -> CIImage { image }
}
