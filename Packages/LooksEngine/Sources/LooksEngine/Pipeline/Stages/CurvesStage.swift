import CoreImage

enum CurvesStage {
    /// pass-through。
    static func apply(_ image: CIImage, _ curves: Curves) -> CIImage { image }
}
