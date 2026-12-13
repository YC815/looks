import CoreGraphics
import Foundation
import Observation

/// 畫面讀的渲染結果。只有 `EditSession` 寫它。
@MainActor
@Observable
final class PreviewState {
    var photoID: UUID?
    var image: CGImage?
    var original: CGImage?
    var originalPhotoID: UUID?
    var noLook: CGImage?
    var overlay: CGImage?
    var thumbs: [UUID: CGImage] = [:]
    var lookThumbs: [UUID: CGImage] = [:]
    var histogram: [CurveChannel: [Double]] = [:]
    var wheelSamples: [[WheelSample]] = [[], [], []]
    var millis: Double = 0
    var lookThumbKey = ""
    var clippingVisible = false
    var areaVisible = false

    static let noLookKey = UUID(uuidString: "00000000-0000-4000-8000-000000000000")!
}
