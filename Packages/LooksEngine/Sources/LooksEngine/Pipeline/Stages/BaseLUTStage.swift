import CoreImage

enum BaseLUTStage {
    /// pass-through：之後用 CIColorCubeWithColorSpace。
    static func apply(_ image: CIImage, _ lut: CubeLUT?) -> CIImage { image }
}
