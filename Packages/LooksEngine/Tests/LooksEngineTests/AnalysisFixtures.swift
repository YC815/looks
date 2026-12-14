import CoreImage
import Foundation
@testable import LooksEngine

/// 程式產生的合成圖與固定遮罩，供分析測試使用。座標：第 0 列在上。
enum Synthetic {
    static let width = 160
    static let height = 120

    static func image(_ pixel: (Int, Int) -> (Float, Float, Float)) -> CIImage {
        var data = [Float](repeating: 1, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                let i = (y * width + x) * 4
                data[i] = r; data[i + 1] = g; data[i + 2] = b
            }
        }
        let bytes = data.withUnsafeBufferPointer { Data(buffer: $0) }
        return CIImage(bitmapData: bytes, bytesPerRow: width * 16, size: CGSize(width: width, height: height),
                       format: .RGBAf, colorSpace: Thumbnail.linearP3)
    }

    /// 決定性的 ±1 雜訊，用來做出紋理。
    static func noise(_ x: Int, _ y: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 73856093 ^ y &* 19349663)
        h = (h ^ (h >> 13)) &* 1274126177
        return Float(h % 2001) / 1000 - 1
    }

    /// 灰階斜坡（水平，lo...hi 線性亮度）乘上通道增益。
    static func gray(lo: Float = 0.04, hi: Float = 0.5, gains: (Double, Double, Double) = (1, 1, 1)) -> CIImage {
        image { x, y in
            let v = lo + (hi - lo) * Float(x) / Float(width - 1) + 0.01 * noise(x, y)
            return (v * Float(gains.0), v * Float(gains.1), v * Float(gains.2))
        }
    }

    /// 上半亮背景，中央一塊主體。主體亮度與紋理幅度可調。
    static func subjectScene(background: Float, subject: Float, texture: Float) -> CIImage {
        image { x, y in
            let inside = subjectRect.contains(x, y)
            let v = inside ? subject * (1 + texture * noise(x, y)) : background * (1 + 0.05 * noise(x, y))
            return (v * 0.9, v, v * 1.1)
        }
    }

    /// 暗底加少量亮點。
    static func nightScene() -> CIImage {
        image { x, y in
            // 3×3 的亮點排成格子（路燈、招牌）：三腳架長曝光的畫面，燈的邊緣是銳利的。
            let spot = x % 16 < 3 && y % 16 < 3
            let v: Float = spot ? 0.8 : 0.003 * (1 + 0.3 * noise(x, y))
            return (v, v * 0.95, v * 0.8)
        }
    }

    static let subjectRect = Rect(x0: 50, y0: 40, x1: 110, y1: 120)

    struct Rect {
        var x0: Int, y0: Int, x1: Int, y1: Int
        func contains(_ x: Int, _ y: Int) -> Bool { x >= x0 && x < x1 && y >= y0 && y < y1 }
    }
}

/// 回傳固定遮罩，取代 Vision。
struct FixedMaskProvider: MaskProviding {
    var subject: Synthetic.Rect?
    var faces: [CGRect] = []

    func masks(for thumbnail: Thumbnail, stats: PixelStats) -> RawMasks {
        guard let rect = subject else { return RawMasks(subject: nil, sky: nil, faces: faces) }
        let sx = Double(thumbnail.width) / Double(Synthetic.width)
        let sy = Double(thumbnail.height) / Double(Synthetic.height)
        var mask = [Float](repeating: 0, count: thumbnail.count)
        for y in 0..<thumbnail.height {
            for x in 0..<thumbnail.width where rect.contains(Int(Double(x) / sx), Int(Double(y) / sy)) {
                mask[y * thumbnail.width + x] = 1
            }
        }
        return RawMasks(subject: mask, sky: nil, faces: faces)
    }
}

struct Scene {
    var name: String
    var image: CIImage
    var metadata: PhotoMetadata
    var provider: FixedMaskProvider

    func analyze(tuning: AnalysisTuning = .standard) -> PhotoAnalysis {
        PhotoAnalyzer(tuning: tuning, maskProvider: provider).analyze(image, metadata: metadata)
    }
}

let dayMetadata = PhotoMetadata(captureDate: Date(timeIntervalSince1970: 1_790_000_000), iso: 50,
                                exposureTime: 1 / 1000, brightnessValue: 8)
let nightMetadata = PhotoMetadata(captureDate: Date(timeIntervalSince1970: 1_790_000_000), iso: 1250,
                                  exposureTime: 1 / 15, brightnessValue: -2)

/// 與 Fixtures/expectations.json 的名稱一一對應。
func syntheticScenes() -> [Scene] {
    let subject = FixedMaskProvider(subject: Synthetic.subjectRect)
    let none = FixedMaskProvider()
    return [
        Scene(name: "day-neutral", image: Synthetic.gray(lo: 0.05, hi: 0.5), metadata: dayMetadata, provider: none),
        Scene(name: "day-no-metadata", image: Synthetic.gray(lo: 0.05, hi: 0.5), metadata: PhotoMetadata(), provider: none),
        Scene(name: "backlit", image: Synthetic.subjectScene(background: 0.5, subject: 0.08, texture: 0.4),
              metadata: dayMetadata, provider: subject),
        Scene(name: "silhouette", image: Synthetic.subjectScene(background: 0.5, subject: 0.008, texture: 0.02),
              metadata: dayMetadata, provider: subject),
        Scene(name: "night", image: Synthetic.nightScene(), metadata: nightMetadata, provider: none),
        Scene(name: "night-no-metadata", image: Synthetic.nightScene(), metadata: PhotoMetadata(), provider: none),
        Scene(name: "clipped", image: Synthetic.image { x, y in
            let v: Float = x > 100 ? 1.0 : 0.12 * (1 + 0.1 * Synthetic.noise(x, y))
            return (v, v, v)
        }, metadata: dayMetadata, provider: none),
        Scene(name: "very-dark-day", image: Synthetic.gray(lo: 0.008, hi: 0.012), metadata: dayMetadata, provider: none),
    ]
}

func loadExpectations() throws -> [String: [String]] {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/expectations.json")
    return try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
}
