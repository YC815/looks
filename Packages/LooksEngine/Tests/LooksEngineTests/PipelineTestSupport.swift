import CoreImage
import Foundation
@testable import LooksEngine

let p3Space = CGColorSpace(name: CGColorSpace.displayP3)!
let testContext = Renderer.makeContext()

typealias Patch = (r: UInt8, g: UInt8, b: UInt8)

/// 每個色塊 size×size，水平排列。值為 Display P3 編碼的 8-bit。
func patchImage(_ patches: [Patch], size: Int = 16) -> CIImage {
    let w = size * patches.count
    var bytes = [UInt8](repeating: 255, count: w * size * 4)
    for y in 0..<size {
        for (k, p) in patches.enumerated() {
            for x in 0..<size {
                let i = (y * w + k * size + x) * 4
                bytes[i] = p.r; bytes[i + 1] = p.g; bytes[i + 2] = p.b
            }
        }
    }
    return CIImage(bitmapData: Data(bytes), bytesPerRow: w * 4, size: CGSize(width: w, height: size),
                   format: .RGBA8, colorSpace: p3Space)
}

func bitmap(_ image: CIImage) -> (bytes: [UInt8], width: Int, height: Int) {
    let w = Int(image.extent.width), h = Int(image.extent.height)
    var out = [UInt8](repeating: 0, count: w * h * 4)
    testContext.render(image, toBitmap: &out, rowBytes: w * 4, bounds: image.extent,
                       format: .RGBA8, colorSpace: p3Space)
    return (out, w, h)
}

/// 每個色塊中心的 RGB。
func patchColors(_ image: CIImage, count: Int, size: Int = 16) -> [[Int]] {
    let (bytes, w, h) = bitmap(image)
    return (0..<count).map { k in
        let i = ((h / 2) * w + k * size + size / 2) * 4
        return [Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])]
    }
}

func maxDiff(_ a: [Int], _ b: [Int]) -> Int { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

func floatPixels(_ image: CIImage) -> [Float] {
    let w = Int(image.extent.width), h = Int(image.extent.height)
    var out = [Float](repeating: 0, count: w * h * 4)
    testContext.render(image, toBitmap: &out, rowBytes: w * 16, bounds: image.extent,
                       format: .RGBAf, colorSpace: Renderer.workingColorSpace)
    return out
}

/// 平滑漸層，各通道不同，64×64。
func gradientImage(_ n: Int = 64) -> CIImage {
    var bytes = [UInt8](repeating: 255, count: n * n * 4)
    for y in 0..<n {
        for x in 0..<n {
            let i = (y * n + x) * 4
            bytes[i] = UInt8(x * 255 / (n - 1))
            bytes[i + 1] = UInt8(y * 255 / (n - 1))
            bytes[i + 2] = UInt8((x + y) * 255 / (2 * (n - 1)))
        }
    }
    return CIImage(bitmapData: Data(bytes), bytesPerRow: n * 4, size: CGSize(width: n, height: n),
                   format: .RGBA8, colorSpace: p3Space)
}

struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

/// 暗主體（中央圓）＋亮背景（上半偏藍的天空）的逆光合成圖與遮罩。
func backlitScene(_ n: Int = 128) -> (image: CIImage, subject: CIImage, sky: CIImage) {
    var img = [UInt8](repeating: 255, count: n * n * 4)
    var sub = [UInt8](repeating: 0, count: n * n * 4)
    var sky = [UInt8](repeating: 0, count: n * n * 4)
    for y in 0..<n {
        for x in 0..<n {
            let i = (y * n + x) * 4
            let inside = hypot(Double(x - n / 2), Double(y - n * 3 / 5)) < Double(n) * 0.22
            let top = y < n / 3
            let c: (UInt8, UInt8, UInt8) = inside ? (40, 32, 28) : (top ? (150, 190, 245) : (215, 205, 190))
            img[i] = c.0; img[i + 1] = c.1; img[i + 2] = c.2
            let s: UInt8 = inside ? 255 : 0
            sub[i] = s; sub[i + 1] = s; sub[i + 2] = s; sub[i + 3] = 255
            let k: UInt8 = top && !inside ? 255 : 0
            sky[i] = k; sky[i + 1] = k; sky[i + 2] = k; sky[i + 3] = 255
        }
    }
    func make(_ b: [UInt8], _ cs: CGColorSpace?) -> CIImage {
        CIImage(bitmapData: Data(b), bytesPerRow: n * 4, size: CGSize(width: n, height: n), format: .RGBA8, colorSpace: cs)
    }
    return (make(img, p3Space), make(sub, nil), make(sky, nil))
}
