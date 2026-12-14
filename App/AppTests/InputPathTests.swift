import XCTest
import CoreImage
import UniformTypeIdentifiers
import LooksEngine
@testable import Looks_macOS

/// 三條「把東西交給 app」的入口，不靠真的拖放：直接呼叫拖放、開啟面板最後都會呼叫的函式。
/// Finder 資料夾拖進來、色卡拖回來、`.cube` 匯入各一組。真人拖放（跨 app 的手勢）仍要真機驗。
@MainActor
final class InputPathTests: XCTestCase {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 內容不是真影像的 .jpg：只測「收哪些檔」，分析會很快讀不出來（真影像會啟動 Vision，測試環境會卡住）。
    private func writeJPEG(_ url: URL) throws {
        try Data([0]).write(to: url)
    }

    private func model() -> AppModel {
        AppModel(library: LookLibrary(directory: tempDir()),
                 store: SessionStore(directory: tempDir().appendingPathComponent("sessions")))
    }

    // MARK: Finder 資料夾拖進視窗

    func testDroppedFolderOpensEveryPhotoInIt() throws {
        let folder = tempDir()
        for n in ["a.jpg", "b.JPG", "c.jpeg"] { try writeJPEG(folder.appendingPathComponent(n)) }
        try Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let m = model()
        m.open(urls: [folder])   // 首頁拖放區與開啟面板收到資料夾網址時呼叫的就是這個
        XCTAssertEqual(m.session?.photos.count, 3, "資料夾裡的三張照片都要進來，文字檔不要")
        XCTAssertFalse(m.noPhotos)
    }

    func testDroppedFolderWithoutPhotosShowsTheNoPhotosAlert() throws {
        let folder = tempDir()
        try Data("x".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        let m = model()
        m.open(urls: [folder])
        XCTAssertNil(m.session)
        XCTAssertTrue(m.noPhotos)
    }

    func testFolderAndLooseFileMixAndDuplicatesCollapse() throws {
        let folder = tempDir(), other = tempDir()
        try writeJPEG(folder.appendingPathComponent("a.jpg"))
        try writeJPEG(other.appendingPathComponent("z.jpg"))
        let m = model()
        m.open(urls: [folder, other.appendingPathComponent("z.jpg"), folder.appendingPathComponent("a.jpg")])
        XCTAssertEqual(m.session?.photos.count, 2)
    }

    func testDroppingFolderOnTheEditorAddsToTheSameSession() throws {
        let first = tempDir(), more = tempDir()
        try writeJPEG(first.appendingPathComponent("a.jpg"))
        try writeJPEG(more.appendingPathComponent("b.jpg"))
        try writeJPEG(more.appendingPathComponent("c.jpg"))
        let m = model()
        m.open(urls: [first])
        let id = m.session?.id
        m.addToSession(urls: [more])
        XCTAssertEqual(m.session?.id, id, "編輯中拖進資料夾是加進同一批")
        XCTAssertEqual(m.session?.photos.count, 3)
    }

    // MARK: 色卡拖回來

    /// 手算一張 level 8 色卡（和 `HaldCLUT.makeIdentity` 同排列），各通道乘上 gain 後存 PNG。
    private func writeGradedHald(to url: URL, gain: (r: Double, g: Double, b: Double)) throws {
        let n = 64, side = 512
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for i in 0..<(side * side) {
            let r = Double(i % n) / 63, g = Double((i / n) % n) / 63, b = Double(i / (n * n)) / 63
            bytes[i * 4] = UInt8((min(r * gain.r, 1) * 255).rounded())
            bytes[i * 4 + 1] = UInt8((min(g * gain.g, 1) * 255).rounded())
            bytes[i * 4 + 2] = UInt8((min(b * gain.b, 1) * 255).rounded())
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    func testHaldRoundTripGivesALookWithoutWarnings() async throws {
        let dir = tempDir()
        let identity = dir.appendingPathComponent("Hald.png")
        try HaldCLUT.writeIdentityPNG(to: identity)
        let m = NewLookModel()
        await m.hald(url: identity, sample: SampleImage.fake())
        XCTAssertNil(m.error)
        XCTAssertTrue(m.warnings.isEmpty, "原樣色卡不該有警告：\(m.warnings)")
        let lut = try XCTUnwrap(m.look?.baseLUT)
        XCTAssertEqual(lut.size, CubeLUT.standardSize)
        XCTAssertNotNil(m.result)
        XCTAssertEqual(m.name, "Hald")
    }

    /// 回歸（獨立測試 N3）：只調了顏色、沒裁切的色卡，不該出現「被裁切過」。
    func testGradedUncroppedHaldHasNoCroppedWarning() async throws {
        let dir = tempDir()
        let graded = dir.appendingPathComponent("warm.png")
        try writeGradedHald(to: graded, gain: (1.25, 1, 0.6))
        let m = NewLookModel()
        await m.hald(url: graded, sample: SampleImage.fake())
        XCTAssertFalse(m.warnings.contains("被裁切過"), "警告：\(m.warnings)")
        let lut = try XCTUnwrap(m.look?.baseLUT)
        let n = lut.size
        let blueAtWhite = lut.data[((n * n * n) - 1) * 3 + 2]
        XCTAssertEqual(blueAtWhite, 0.6, accuracy: 0.03, "藍色通道要被壓到約 0.6")
    }

    func testNonImageDroppedAsHaldReportsUnreadable() async throws {
        let bad = tempDir().appendingPathComponent("x.png")
        try Data("nope".utf8).write(to: bad)
        let m = NewLookModel()
        await m.hald(url: bad, sample: SampleImage.fake())
        XCTAssertEqual(m.error, "讀不懂這個檔")
        XCTAssertNil(m.look)
    }

    // MARK: .cube 匯入

    func testCubeImportBuildsALookFromTheFile() async throws {
        let dir = tempDir()
        var lut = CubeLUT.identity(size: 17)
        for i in stride(from: 0, to: lut.data.count, by: 3) { lut.data[i + 2] *= 0.5 }   // 藍色減半
        let url = dir.appendingPathComponent("blue-half.cube")
        try lut.cubeString().write(to: url, atomically: true, encoding: .utf8)
        let m = NewLookModel()
        await m.cube(url: url, sample: SampleImage.fake())
        XCTAssertNil(m.error)
        XCTAssertEqual(m.name, "blue-half")
        let out = try XCTUnwrap(m.look?.baseLUT)
        XCTAssertEqual(out.size, CubeLUT.standardSize)
        XCTAssertEqual(out.data[(out.size * out.size * out.size - 1) * 3 + 2], 0.5, accuracy: 0.02)
    }

    func testBrokenCubeReportsUnreadable() async throws {
        let url = tempDir().appendingPathComponent("broken.cube")
        try "LUT_3D_SIZE 2\n0 0 0\n".write(to: url, atomically: true, encoding: .utf8)
        let m = NewLookModel()
        await m.cube(url: url, sample: SampleImage.fake())
        XCTAssertEqual(m.error, "讀不懂這個檔")
        XCTAssertNil(m.look)
    }

    // MARK: 按住 \ 的模式

    func testBackslashModes() {
        XCTAssertEqual(HoldMode.forBackslash(step: .correction, shift: false), .original)
        XCTAssertEqual(HoldMode.forBackslash(step: .look, shift: false), .noLook)
        XCTAssertEqual(HoldMode.forBackslash(step: .look, shift: true), .original, "⇧\\ 一律看原圖")
        XCTAssertEqual(HoldMode.forBackslash(step: .export, shift: true), .original)
    }
}
