import CoreImage
import Foundation
import LooksEngine

let usage = """
用法：
  looks contact-sheet <輸入資料夾> <輸出資料夾>   每張照片輸出「原圖｜渲染後」橫向拼圖 PNG
  looks --help                                     顯示此說明
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func contactSheet(input: URL, output: URL) throws {
    let urls = try ImageLoader.imageURLs(in: input)
    if urls.isEmpty {
        print("沒有找到照片（HEIC／JPEG／PNG）：\(input.path)")
        return
    }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    var look = Look.neutral
    look.basic.exposure = 0.3
    let renderer = Renderer()
    let context = Renderer.makeContext()
    for url in urls {
        let original = try ImageLoader.load(url)
        let rendered = renderer.render(original, correction: .neutral, look: look,
                                       application: LookApplication(), delta: nil)
        let origin = original.extent.origin
        let width = original.extent.width
        let moved = rendered.transformed(by: CGAffineTransform(
            translationX: width - origin.x, y: -origin.y))
        let sheet = moved.composited(over: original.transformed(
            by: CGAffineTransform(translationX: -origin.x, y: -origin.y)))
        let cropped = sheet.cropped(to: CGRect(x: 0, y: 0, width: width * 2, height: original.extent.height))
        let name = url.deletingPathExtension().lastPathComponent + ".png"
        try ImageExporter.png(cropped, context: context).write(to: output.appendingPathComponent(name))
        print("已輸出 \(name)")
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "--help", "-h", nil:
    print(usage)
case "contact-sheet":
    guard args.count == 3 else { fail("參數數量錯誤。\n" + usage) }
    do {
        try contactSheet(input: URL(fileURLWithPath: args[1]), output: URL(fileURLWithPath: args[2]))
    } catch {
        fail("錯誤：\(error)")
    }
default:
    fail("未知指令：\(args[0])\n" + usage)
}
