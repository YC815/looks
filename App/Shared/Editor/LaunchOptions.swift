import Foundation

/// 除錯用啟動參數：`-open <路徑>`、`-step correction|look|export`、`-tool basic|curves|mixer|grading|masks|texture`、
/// `-look <內建 Look 名稱>`、`-wall 1`、`-current <序號>`。用來重現狀態與截圖。
struct LaunchOptions {
    var open: [URL] = []
    var step: EditStep?
    var tool: EditTool?
    var look: String?
    var wall = false
    var current: Int?
    var intensity: Double?
    /// `-mode quick`：照「快速出圖」開；`-mode play`：照「慢慢調」開。
    var mode: String?

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        func value(_ flag: String) -> String? {
            guard let i = arguments.firstIndex(of: flag), arguments.indices.contains(i + 1) else { return nil }
            return arguments[i + 1]
        }
        open = value("-open").map { [URL(fileURLWithPath: $0)] } ?? []
        step = value("-step").flatMap { EditStep(rawValue: $0) }
        tool = value("-tool").flatMap { name in
            name == "grading" ? .wheels : EditTool(rawValue: name)
        }
        look = value("-look")
        wall = value("-wall") == "1"
        current = value("-current").flatMap { Int($0) }
        intensity = value("-strength").flatMap { Double($0) }
        mode = value("-mode")
    }

    var isActive: Bool { !open.isEmpty }
}
