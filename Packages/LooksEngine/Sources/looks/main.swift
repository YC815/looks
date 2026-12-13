import CoreImage
import Foundation
import LooksEngine

let usage = """
用法：
  looks analyze <照片資料夾> <輸出.json>
  looks contact-sheet <照片資料夾> <輸出資料夾> [--looks <.look 資料夾>] [--cell <每格長邊像素，預設 600>]
  looks look-distance <照片資料夾> [--looks <.look 資料夾>]
  looks similar <參考圖> <輸出.look>
  looks hald-identity <輸出.png>
  looks hald-extract <色卡> <輸出.look>
  looks pair-fit <前圖> <後圖> <輸出.look>
  looks render <照片> <.look> <輸出.heic>
  looks --help
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func url(_ path: String) -> URL { URL(fileURLWithPath: path) }

/// 取出 `--name <值>` 並從參數中移除。
func takeOption(_ name: String, from args: inout [String]) -> String? {
    guard let flag = args.firstIndex(of: name) else { return nil }
    guard flag + 1 < args.count else { fail("\(name) 需要一個值\n" + usage) }
    let value = args[flag + 1]
    args.removeSubrange(flag...(flag + 1))
    return value
}

func parseArguments() -> (args: [String], looks: URL?, cell: Double) {
    var args = Array(CommandLine.arguments.dropFirst())
    let looks = takeOption("--looks", from: &args).map(url)
    let cell = takeOption("--cell", from: &args).flatMap(Double.init) ?? 600
    return (args, looks, cell)
}

let (args, looksFolder, cellEdge) = parseArguments()

func run(_ count: Int, _ body: ([String]) throws -> Void) {
    guard args.count == count + 1 else { fail("參數數量錯誤。\n" + usage) }
    do { try body(Array(args.dropFirst())) } catch { fail("錯誤：\(error)") }
}

switch args.first {
case "--help", "-h", nil:
    print(usage)
case "analyze":
    run(2) { try Commands.analyze(folder: url($0[0]), output: url($0[1])) }
case "contact-sheet":
    run(2) { try Commands.contactSheet(input: url($0[0]), output: url($0[1]), looks: looksFolder, cellEdge: cellEdge) }
case "look-distance":
    run(1) { try Commands.lookDistance(input: url($0[0]), looks: looksFolder) }
case "similar":
    run(2) { try Commands.similar(reference: url($0[0]), output: url($0[1])) }
case "hald-identity":
    run(1) { try HaldCLUT.writeIdentityPNG(to: url($0[0])) }
case "hald-extract":
    run(2) { try Commands.haldExtract(chart: url($0[0]), output: url($0[1])) }
case "pair-fit":
    run(3) { try Commands.pairFit(before: url($0[0]), after: url($0[1]), output: url($0[2])) }
case "render":
    run(3) { try Commands.render(photo: url($0[0]), look: url($0[1]), output: url($0[2])) }
default:
    fail("未知指令：\(args[0])\n" + usage)
}
