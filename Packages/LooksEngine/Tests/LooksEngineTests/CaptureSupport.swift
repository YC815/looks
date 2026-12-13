import CoreImage
import Foundation
@testable import LooksEngine

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func makeImage(width: Int, height: Int, _ f: (Int, Int) -> SIMD3<Float>) -> CIImage {
    var bytes = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let c = f(x, y)
            for k in 0..<3 { bytes[(y * width + x) * 4 + k] = UInt8((min(max(c[k], 0), 1) * 255).rounded()) }
        }
    }
    return CIImage(bitmapData: Data(bytes), bytesPerRow: width * 4, size: CGSize(width: width, height: height),
                   format: .RGBA8, colorSpace: srgb)
}

func readPixels(_ image: CIImage) throws -> PixelGrid {
    try PixelGrid.render(image, width: Int(image.extent.width), height: Int(image.extent.height))
}

/// 確定性的偽亂數（SplitMix64）。
struct Rng {
    var state: UInt64
    mutating func next() -> Float {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }
}

/// 均勻亂數色，涵蓋整個 RGB 立方。
func noiseImage(size: Int, seed: UInt64) -> CIImage {
    var rng = Rng(state: seed)
    return makeImage(width: size, height: size) { _, _ in SIMD3(rng.next(), rng.next(), rng.next()) }
}

/// 平滑的彩色斑塊，與亂數圖完全不同的統計。
func blobImage(width: Int, height: Int) -> CIImage {
    makeImage(width: width, height: height) { x, y in
        let u = Float(x) / Float(width), v = Float(y) / Float(height)
        return SIMD3(0.5 + 0.5 * sinf(6 * u + 1), 0.5 + 0.5 * sinf(5 * v + 2 * u), 0.5 + 0.5 * cosf(4 * (u + v)))
    }
}

/// 測試用的非平凡轉換：S 曲線、跨通道混色、飽和度提升、冷暖偏移。
func testTransform(_ c: SIMD3<Float>) -> SIMD3<Float> {
    func sCurve(_ v: Float) -> Float { v + 0.6 * v * (1 - v) * (2 * v - 1) }
    var m = SIMD3<Float>(
        0.9 * c.x + 0.08 * c.y + 0.02 * c.z,
        0.03 * c.x + 0.92 * c.y + 0.05 * c.z,
        0.0 * c.x + 0.06 * c.y + 0.94 * c.z)
    let luma = 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
    m = SIMD3(repeating: luma) + 1.3 * (m - SIMD3(repeating: luma))
    m += SIMD3(0.03, 0.0, -0.04)
    return SIMD3(sCurve(min(max(m.x, 0), 1)), sCurve(min(max(m.y, 0), 1)), sCurve(min(max(m.z, 0), 1)))
}

func apply(_ f: (SIMD3<Float>) -> SIMD3<Float>, to image: CIImage) throws -> CIImage {
    let g = try readPixels(image)
    return makeImage(width: g.width, height: g.height) { x, y in f(g.pixel(y * g.width + x)) }
}

/// 用 Core Image 的 3D LUT 濾鏡套用查色表（sRGB 編碼空間）。
func applyWithCoreImage(_ lut: CubeLUT, to image: CIImage) -> CIImage {
    var bytes: [Float] = []
    for i in stride(from: 0, to: lut.data.count, by: 3) {
        bytes += [lut.data[i], lut.data[i + 1], lut.data[i + 2], 1]
    }
    let data = bytes.withUnsafeBufferPointer { Data(buffer: $0) }
    let f = CIFilter(name: "CIColorCubeWithColorSpace")!
    f.setValue(lut.size, forKey: "inputCubeDimension")
    f.setValue(data, forKey: "inputCubeData")
    f.setValue(srgb, forKey: "inputColorSpace")
    f.setValue(image, forKey: kCIInputImageKey)
    return f.outputImage!
}
