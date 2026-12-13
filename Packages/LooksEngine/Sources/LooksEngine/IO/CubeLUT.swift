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
                size = n
            case "DOMAIN_MIN":
                dmin = try floats(parts.dropFirst(), line: index + 1)
            case "DOMAIN_MAX":
                dmax = try floats(parts.dropFirst(), line: index + 1)
            default:
                data += try floats(parts[...], line: index + 1)
            }
        }
        guard let n = size else { throw ParseError.missingSize }
        let expected = n * n * n
        guard data.count == expected * 3 else {
            throw ParseError.rowCountMismatch(expected: expected, actual: data.count / 3)
        }
        return CubeLUT(title: title, size: n, domainMin: dmin, domainMax: dmax, data: data)
    }

    private static func floats(_ parts: ArraySlice<String>, line: Int) throws -> [Float] {
        let values = parts.compactMap(Float.init)
        guard values.count == 3, parts.count == 3 else { throw ParseError.invalidLine(line) }
        return values
    }
}
