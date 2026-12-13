import CoreImage

enum GradingStage {
    /// pass-through。
    static func apply(_ image: CIImage, _ grading: ColorGrading) -> CIImage { image }
}
