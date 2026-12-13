import Foundation

/// Look <-> JSON，副檔名 `.look`。
public enum LookFile {
    public static let fileExtension = "look"

    public static func encode(_ look: Look) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(look)
    }

    public static func decode(_ data: Data) throws -> Look {
        try JSONDecoder().decode(Look.self, from: data)
    }

    public static func read(_ url: URL) throws -> Look { try decode(Data(contentsOf: url)) }

    public static func write(_ look: Look, to url: URL) throws { try encode(look).write(to: url) }
}
