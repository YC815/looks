import CoreImage

enum TextureStage {
    /// pass-through。
    static func apply(_ image: CIImage, _ texture: Texture) -> CIImage { image }
}
