import Foundation

/// 3D LUT。`data` 為 N^3 組 RGB，紅色變動最快。
public struct CubeLUT: Codable, Sendable, Equatable {
    public var title: String
    public var size: Int
    public var domainMin: [Float]
    public var domainMax: [Float]
    public var data: [Float]

    public init(title: String = "", size: Int, domainMin: [Float] = [0, 0, 0],
                domainMax: [Float] = [1, 1, 1], data: [Float]) {
        self.title = title
        self.size = size
        self.domainMin = domainMin
        self.domainMax = domainMax
        self.data = data
    }

    public enum ParseError: Error, Equatable {
        case missingSize
        case invalidLine(Int)
        case rowCountMismatch(expected: Int, actual: Int)
        /// 只支援 3D 查色表；`LUT_1D_SIZE` 會得到這個錯誤。
        case unsupported1D
        case sizeOutOfRange(Int)
        case invalidDomain
        case nonFiniteValue
    }

    public static func parse(_ text: String) throws -> CubeLUT {
        var title = ""
        var size: Int?
        var dmin: [Float] = [0, 0, 0]
        var dmax: [Float] = [1, 1, 1]
        var data: [Float] = []
        for (index, raw) in text.split(whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let parts = line.split(whereSeparator: \.isWhitespace).map(String.init)
            switch parts[0] {
            case "TITLE":
                title = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            case "LUT_3D_SIZE":
                guard parts.count == 2, let n = Int(parts[1]), n > 1 else { throw ParseError.invalidLine(index + 1) }
                guard n <= 256 else { throw ParseError.sizeOutOfRange(n) }
                size = n
            case "LUT_1D_SIZE":
                throw ParseError.unsupported1D
            case "DOMAIN_MIN":
                dmin = try floats(parts.dropFirst(), line: index + 1)
            case "DOMAIN_MAX":
                dmax = try floats(parts.dropFirst(), line: index + 1)
            default:
                data += try floats(parts[...], line: index + 1)
            }
        }
        guard let n = size else { throw ParseError.missingSize }
        guard (0..<3).allSatisfy({ dmax[$0] > dmin[$0] }) else { throw ParseError.invalidDomain }
        let expected = n * n * n
        guard data.count == expected * 3 else {
            throw ParseError.rowCountMismatch(expected: expected, actual: data.count / 3)
        }
        guard data.allSatisfy(\.isFinite) else { throw ParseError.nonFiniteValue }
        return CubeLUT(title: title, size: n, domainMin: dmin, domainMax: dmax, data: data)
    }

    private static func floats(_ parts: ArraySlice<String>, line: Int) throws -> [Float] {
        let values = parts.compactMap(Float.init)
        guard values.count == 3, parts.count == 3 else { throw ParseError.invalidLine(line) }
        return values
    }
}

// MARK: - 建立、查表、重取樣、寫出

extension CubeLUT {
    public static let standardSize = 33

    /// 輸出等於輸入的查色表，domain 為 0...1。
    public static func identity(size: Int = standardSize, title: String = "") -> CubeLUT {
        var data = [Float](repeating: 0, count: size * size * size * 3)
        let step = 1 / Float(size - 1)
        var i = 0
        for b in 0..<size {
            for g in 0..<size {
                for r in 0..<size {
                    data[i] = Float(r) * step
                    data[i + 1] = Float(g) * step
                    data[i + 2] = Float(b) * step
                    i += 3
                }
            }
        }
        return CubeLUT(title: title, size: size, data: data)
    }

    /// 三線性查表（向量版）。見 `sample(_:_:_:)`。
    public func sample(_ rgb: SIMD3<Float>) -> SIMD3<Float> { sample(rgb.x, rgb.y, rgb.z) }

    /// 三線性查表。輸入為 sRGB 編碼值（查色表 domain 內的值），超出範圍或 NaN 夾住。
    /// `data` 紅色變動最快。Capture 與 Pipeline 共用這一個實作。
    public func sample(_ r: Float, _ g: Float, _ b: Float) -> SIMD3<Float> {
        let n = size
        let last = Float(n - 1)
        func axis(_ v: Float, _ k: Int) -> (Int, Float) {
            let span = domainMax[k] - domainMin[k]
            let t = (v - domainMin[k]) / span
            let u = (t.isNaN ? 0 : min(max(t, 0), 1)) * last
            let i = min(Int(u), n - 2)
            return (i, u - Float(i))
        }
        let (r0, fr) = axis(r, 0), (g0, fg) = axis(g, 1), (b0, fb) = axis(b, 2)
        var out = SIMD3<Float>(repeating: 0)
        for db in 0...1 {
            for dg in 0...1 {
                for dr in 0...1 {
                    let w = (dr == 1 ? fr : 1 - fr) * (dg == 1 ? fg : 1 - fg) * (db == 1 ? fb : 1 - fb)
                    let base = (((b0 + db) * n + g0 + dg) * n + r0 + dr) * 3
                    out += w * SIMD3<Float>(data[base], data[base + 1], data[base + 2])
                }
            }
        }
        return out
    }

    /// 重取樣成 `size` 格、domain 0...1 的查色表。
    public func resampled(to newSize: Int = standardSize) -> CubeLUT {
        var out = [Float](repeating: 0, count: newSize * newSize * newSize * 3)
        let step = 1 / Float(newSize - 1)
        var i = 0
        for b in 0..<newSize {
            for g in 0..<newSize {
                for r in 0..<newSize {
                    // 新查色表的輸入值 t（0...1）直接當成原查色表 domain 內的輸入值。
                    let v = sample(Float(r) * step, Float(g) * step, Float(b) * step)
                    out[i] = v.x
                    out[i + 1] = v.y
                    out[i + 2] = v.z
                    i += 3
                }
            }
        }
        return CubeLUT(title: title, size: newSize, data: out)
    }

    /// 輸出 Adobe／Resolve 通用的 `.cube` 文字。
    public func cubeString() -> String {
        var lines = ["TITLE \"\(title)\"", "LUT_3D_SIZE \(size)"]
        if domainMin != [0, 0, 0] || domainMax != [1, 1, 1] {
            lines.append("DOMAIN_MIN " + domainMin.map { String($0) }.joined(separator: " "))
            lines.append("DOMAIN_MAX " + domainMax.map { String($0) }.joined(separator: " "))
        }
        lines.reserveCapacity(lines.count + size * size * size)
        for i in stride(from: 0, to: data.count, by: 3) {
            lines.append(String(format: "%.6f %.6f %.6f", data[i], data[i + 1], data[i + 2]))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
