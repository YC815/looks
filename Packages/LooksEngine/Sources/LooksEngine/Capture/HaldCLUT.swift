import CoreImage
import Foundation

/// Hald 色卡：level L 的圖邊長 L³，查色表每軸 L² 格。像素順序紅變動最快，
/// 與 `CubeLUT.data` 的順序一致，所以像素 i 就是第 i 個格點。色彩空間為 sRGB 編碼值。
public enum HaldCLUT {
    public enum Issue: Equatable, Sendable {
        /// 圖不是標準邊長，被縮放過；已重取樣回標準尺寸，精度會下降。
        case scaled(from: Int, expected: Int)
        /// 像素排列和標準色卡錯位（每列的「換列」落差不在列尾），圖被裁切或位移過。
        case cropped
        /// 相鄰格點的二階差分過大：被加了顆粒或雜訊。
        case noisy
        /// 查色表沿軸向不單調：疑似暗角或其他隨位置變化的處理。
        case spatialDistortion
    }

    public enum ExtractError: Error, Equatable {
        /// 長寬不同，無法還原（被非等比裁切）。
        case notSquare(width: Int, height: Int)
        case invalidLevel
    }

    public struct Extraction: Sendable {
        public let lut: CubeLUT
        public let issues: [Issue]
    }

    /// 顆粒與暗角偵測門檻（二階差分的 99 分位、單調性違反比例）。
    static let noiseThreshold: Float = 0.05
    static let monotonicTolerance: Float = 0.02
    static let monotonicViolationRatio = 0.01

    public static func side(level: Int) -> Int { level * level * level }

    public static func makeIdentity(level: Int = 8) -> CIImage {
        let n = level * level, side = side(level: level)
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        let scale = 255 / Float(n - 1)
        for i in 0..<(side * side) {
            bytes[i * 4] = UInt8((Float(i % n) * scale).rounded())
            bytes[i * 4 + 1] = UInt8((Float((i / n) % n) * scale).rounded())
            bytes[i * 4 + 2] = UInt8((Float(i / (n * n)) * scale).rounded())
        }
        return CIImage(bitmapData: Data(bytes), bytesPerRow: side * 4,
                       size: CGSize(width: side, height: side), format: .RGBA8,
                       colorSpace: PixelGrid.colorSpace)
    }

    /// 無損 PNG（sRGB）。
    public static func writeIdentityPNG(to url: URL, level: Int = 8) throws {
        try PixelGrid.context.writePNGRepresentation(
            of: makeIdentity(level: level), to: url, format: .RGBA8,
            colorSpace: PixelGrid.colorSpace, options: [:])
    }

    public static func extract(from image: CIImage, level: Int = 8,
                               outputSize: Int = CubeLUT.standardSize) throws -> Extraction {
        guard level >= 2 else { throw ExtractError.invalidLevel }
        let w = Int(image.extent.width.rounded()), h = Int(image.extent.height.rounded())
        guard abs(w - h) <= 1 else { throw ExtractError.notSquare(width: w, height: h) }
        let expected = side(level: level), n = level * level
        var issues: [Issue] = []
        if w != expected { issues.append(.scaled(from: w, expected: expected)) }
        let grid = try PixelGrid.render(image, width: expected, height: expected)
        if isMisaligned(grid, n: n) { issues.append(.cropped) }

        let lut = CubeLUT(title: "Hald", size: n, data: grid.rgb)
        if roughness(lut) > noiseThreshold {
            issues.append(.noisy)
        } else if monotonicViolations(lut) > monotonicViolationRatio {
            issues.append(.spatialDistortion)
        }
        return Extraction(lut: n == outputSize ? lut : lut.resampled(to: outputSize), issues: issues)
    }

    /// 色卡每 n 個像素是一列（紅軸從 0 走到 1），列尾接下一列開頭時各通道會大幅回落。
    /// 沒被動過位置的圖，每一列最大的回落一定出現在列尾；裁切、位移後回落會落在別的位置。
    /// 只看排列，不看顏色：套了任何 Look（黑點抬高、白點變色、色偏）的色卡都照樣判得對。
    /// 回落太淺（整張幾乎沒有列尾落差，例如被壓成單色）的圖判斷不了，當作沒問題。
    static func isMisaligned(_ grid: PixelGrid, n: Int) -> Bool {
        let rows = grid.width * grid.height / n
        var measurable = 0, aligned = 0
        for row in 0..<(rows - 1) {
            var worst: Float = 0, at = 0
            for k in 0..<n {
                let a = grid.pixel(row * n + k), b = grid.pixel(row * n + k + 1)
                let drop = (b - a).sum()
                if drop < worst { worst = drop; at = k }
            }
            guard worst < -0.3 else { continue }
            measurable += 1
            if at == n - 1 { aligned += 1 }
        }
        guard measurable >= max(16, rows / 4) else { return false }
        return Double(aligned) / Double(measurable) < 0.8
    }

    /// 沿紅軸（相鄰像素）二階差分絕對值的 99 分位。
    static func roughness(_ lut: CubeLUT) -> Float {
        let n = lut.size
        var bins = [Int](repeating: 0, count: 501)
        var total = 0
        for row in 0..<(n * n) {
            for r in 1..<(n - 1) {
                let base = (row * n + r) * 3
                for c in 0..<3 {
                    let d = abs(lut.data[base - 3 + c] - 2 * lut.data[base + c] + lut.data[base + 3 + c])
                    bins[min(500, Int(d * 500))] += 1
                    total += 1
                }
            }
        }
        var acc = 0
        for (i, count) in bins.enumerated() {
            acc += count
            if Double(acc) >= 0.99 * Double(total) { return Float(i + 1) / 500 }
        }
        return 1
    }

    /// 各通道沿自己的軸向下降超過容許值的比例。
    static func monotonicViolations(_ lut: CubeLUT) -> Double {
        let n = lut.size
        let strides = [1, n, n * n]
        var bad = 0, total = 0
        for b in 0..<n {
            for g in 0..<n {
                for r in 0..<n {
                    let coords = [r, g, b]
                    let node = (b * n + g) * n + r
                    for axis in 0..<3 where coords[axis] < n - 1 {
                        let next = node + strides[axis]
                        if lut.data[next * 3 + axis] - lut.data[node * 3 + axis] < -monotonicTolerance { bad += 1 }
                        total += 1
                    }
                }
            }
        }
        return Double(bad) / Double(total)
    }
}
