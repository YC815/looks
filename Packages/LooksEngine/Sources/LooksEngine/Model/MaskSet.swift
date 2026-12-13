import CoreImage
import CoreGraphics

/// 一張照片的自動遮罩。值域 0...1 的灰階影像，尺寸與要渲染的影像相同。
/// 由 Analysis 產生，交給 Renderer 使用。
public struct MaskSet: @unchecked Sendable {
    public var subject: CIImage?
    public var sky: CIImage?
    /// 人臉位置，正規化座標（0...1，原點左下）。
    public var faces: [CGRect]

    public init(subject: CIImage? = nil, sky: CIImage? = nil, faces: [CGRect] = []) {
        self.subject = subject
        self.sky = sky
        self.faces = faces
    }

    public static let none = MaskSet()
}
