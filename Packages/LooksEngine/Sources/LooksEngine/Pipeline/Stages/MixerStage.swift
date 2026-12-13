import CoreImage

enum MixerStage {
    /// pass-through。
    static func apply(_ image: CIImage, _ mixer: ColorMixer) -> CIImage { image }
}
