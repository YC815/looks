import Foundation
import LooksEngine

/// 把找風格的候選寫成 .look，好拿去跑 contact-sheet、transfer-report。
enum ExploreLooks {
    static func run(output: URL) throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var i = 0
        func write(_ name: String, _ v: StyleVector) throws {
            var look = StyleExplorer.apply(v, to: .neutral)
            look.name = name
            look.id = UUID()
            i += 1
            try LookFile.write(look, to: output.appendingPathComponent(String(format: "%02d-%@.look", i, name)))
        }
        for d in StyleExplorer.directions { try write(d.name, d.vector) }
        // 從「暖調底片」出發的一組環形對照的四個角：最極端的組合。
        let film = StyleExplorer.directions[1].vector
        for (x, y) in StyleExplorer.axisPairs {
            let r = StyleExplorer.ring(around: film, x: x, y: y, scale: 1)
            for (row, col) in [(0, 0), (0, 2), (2, 0), (2, 2)] {
                try write("底片\(x.rawValue)\(col == 2 ? "+" : "-")\(y.rawValue)\(row == 0 ? "+" : "-")", r[row][col])
            }
        }
    }
}
