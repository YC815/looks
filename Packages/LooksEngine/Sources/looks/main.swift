import CoreImage
import Foundation
import LooksEngine

let usage = """
用法：
  looks analyze <照片資料夾> <輸出.json>
  looks contact-sheet <照片資料夾> <輸出資料夾> [--looks <.look 資料夾>] [--cell <每格長邊像素，預設 600>]
  looks look-distance <照片資料夾> [--looks <.look 資料夾>]
  looks probe <照片> <x0> <y0> <x1> <y1> <輸出.jpg>   （區域用 0…1 正規化座標，左上為原點）
  looks neutral-dark <照片資料夾>   （近中性深色像素在各內建 Look 下的彩度）
  looks similar <參考圖> <輸出.look>
  looks similar-sheet <參考圖資料夾> <測試照片資料夾> <輸出資料夾> [--cell 長邊像素，預設 600]   （參考圖｜前 3 張照片套上推出的 Look）
  looks hald-identity <輸出.png>
  looks hald-extract <色卡> <輸出.look>
  looks pair-fit <前圖> <後圖> <輸出.look>
  looks fold-light <Look 資料夾> <照片資料夾> <輸出資料夾>   （光線參數換算成亮度曲線，量前後色差）
  looks explore-looks <輸出資料夾>   （「用挑的找風格」八個方向與一組環形對照，存成 .look）
  looks transfer-report <照片資料夾> [--looks 資料夾] [--csv 輸出.csv]   （每個 Look 套到整批的穩定度）
  looks render <照片> <.look> <輸出.heic>
  looks bench <照片> [--edge 1600] [--lut 33] [--frames 60] [--field 512] [--cache 1] [--draft 0]   （預覽路徑每幀耗時）
  looks render-ref <照片> <內建 Look 序號 0–5> <輸出.png>   （全尺寸參考輸出，供改動前後逐像素比對）
  looks draft-error <照片>   （拖動中草稿品質與完整品質的差異）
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
case "probe":
    run(6) { a in
        let r = a[1...4].compactMap(Double.init)
        guard r.count == 4 else { fail("座標必須是數字\n" + usage) }
        try Commands.probe(photo: url(a[0]), rect: r, output: url(a[5]))
    }
case "fold-light":
    run(3) { try FoldLight.run(looks: url($0[0]), photos: url($0[1]), output: url($0[2])) }
case "explore-looks":
    run(1) { try ExploreLooks.run(output: url($0[0])) }
case "transfer-report":
    var rest = args
    let csv = takeOption("--csv", from: &rest).map(url)
    guard rest.count == 2 else { fail("參數數量錯誤。\n" + usage) }
    do { try TransferReport.run(input: url(rest[1]), looks: looksFolder, csv: csv) } catch { fail("錯誤：\(error)") }
case "neutral-dark":
    run(1) { try Commands.neutralDark(input: url($0[0])) }
case "similar":
    run(2) { try Commands.similar(reference: url($0[0]), output: url($0[1])) }
case "similar-sheet":
    run(3) { try Commands.similarSheet(references: url($0[0]), photos: url($0[1]), output: url($0[2]), cellEdge: cellEdge) }
case "hald-identity":
    run(1) { try HaldCLUT.writeIdentityPNG(to: url($0[0])) }
case "hald-extract":
    run(2) { try Commands.haldExtract(chart: url($0[0]), output: url($0[1])) }
case "pair-fit":
    run(3) { try Commands.pairFit(before: url($0[0]), after: url($0[1]), output: url($0[2])) }
case "render":
    run(3) { try Commands.render(photo: url($0[0]), look: url($0[1]), output: url($0[2])) }
case "bench":
    var rest = args
    let edge = takeOption("--edge", from: &rest).flatMap(Int.init) ?? 1600
    let lut = takeOption("--lut", from: &rest).flatMap(Int.init) ?? 33
    let frames = takeOption("--frames", from: &rest).flatMap(Int.init) ?? 60
    let field = takeOption("--field", from: &rest).flatMap(Int.init) ?? 512
    let cached = (takeOption("--cache", from: &rest) ?? "1") != "0"
    let draft = (takeOption("--draft", from: &rest) ?? "0") == "1"
    guard rest.count == 2 else { fail("參數數量錯誤。\n" + usage) }
    do { try Bench.run(photo: url(rest[1]), edge: edge, lutSize: lut, fieldEdge: field, frames: frames, cached: cached, draft: draft) } catch { fail("錯誤：\(error)") }
case "draft-error":
    run(1) { try Bench.draftError(photo: url($0[0])) }
case "render-ref":
    run(3) { a in
        guard let i = Int(a[1]), BuiltinLooks.all.indices.contains(i) else { fail("Look 序號 0–5") }
        try Bench.renderRef(photo: url(a[0]), lookIndex: i, output: url(a[2]))
    }
default:
    fail("未知指令：\(args[0])\n" + usage)
}
