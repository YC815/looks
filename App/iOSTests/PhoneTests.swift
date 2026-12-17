import XCTest
import Vision
import CoreImage
import LooksEngine
@testable import Looks

@MainActor
final class PhoneTests: XCTestCase {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func session(photos n: Int = 3) -> EditSession {
        let lib = LookLibrary(directory: tempDir())
        return EditSession(urls: (0..<n).map { URL(fileURLWithPath: "/tmp/p\($0).jpg") }, library: lib)
    }

    func testImporterKeepsReferencedFilesOnly() throws {
        let keep = PhotoImporter.newURL(ext: "heic")
        let drop = PhotoImporter.newURL(ext: "jpg")
        try Data([1]).write(to: keep)
        try Data([2]).write(to: drop)
        PhotoImporter.cleanup(keeping: [keep.path])
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: drop.path))
        try? FileManager.default.removeItem(at: keep)
    }

    func testImporterDefaultsExtension() {
        XCTAssertEqual(PhotoImporter.newURL(ext: "").pathExtension, "heic")
        XCTAssertEqual(PhotoImporter.newURL(ext: "JPG").pathExtension, "jpg")
    }

    func testExportStartsPendingAndReportsOutputs() {
        let s = session(photos: 2)
        for e in s.photos { e.status = .ready }
        let job = s.makeExportJob(directory: tempDir())
        XCTAssertEqual(job.doneCount, 0)
        XCTAssertFalse(job.isFinished)
        XCTAssertFalse(job.isRunning)
        XCTAssertTrue(job.failedIDs.isEmpty)
        XCTAssertFalse(job.permissionDenied)
    }

    func testStrengthKnobUndoRedo() {
        let s = session()
        s.setKnob(.strength, 40)
        s.endEditing()
        XCTAssertEqual(s.knob(.strength), 40, accuracy: 0.001)
        s.undo()
        XCTAssertEqual(s.knob(.strength), 100, accuracy: 0.001)
        s.redo()
        XCTAssertEqual(s.knob(.strength), 40, accuracy: 0.001)
    }

    func testOnlyThisPhotoWritesDeltaAndClearRemovesIt() {
        let s = session()
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.setKnob(.strength, 50)
        s.endEditing()
        XCTAssertTrue(s.isEdited(id))
        XCTAssertFalse(s.isEdited(s.photos[0].id))
        s.clearDelta([id])
        XCTAssertFalse(s.isEdited(id))
    }

    func testRemovePhotosKeepsAtLeastOne() {
        let s = session(photos: 2)
        s.removePhotos([s.photos[0].id])
        XCTAssertEqual(s.photos.count, 1)
        s.removePhotos([s.photos[0].id])
        XCTAssertEqual(s.photos.count, 1)
    }

    func testLookImportRoundTrip() throws {
        let lib = LookLibrary(directory: tempDir())
        var look = Look(name: "測試")
        look.basic.contrast = 0.3
        let url = tempDir().appendingPathComponent("測試.look")
        try LookFile.write(look, to: url)
        let item = try lib.importFile(url)
        XCTAssertEqual(item.name, "測試")
        XCTAssertEqual(item.look.basic.contrast, 0.3, accuracy: 1e-9)
    }

    func testMixerBandHelpers() {
        var mixer = ColorMixer()
        mixer.setBand(5) { $0.hue = 0.4 }
        XCTAssertEqual(mixer.bands[5].hue, 0.4, accuracy: 1e-9)
        XCTAssertEqual(mixer.blue.hue, 0.4, accuracy: 1e-9)
        XCTAssertEqual(mixer.bands[0], BandAdjustment())
    }

    func testModifiedToolsFollowLook() {
        let s = session()
        XCTAssertTrue(s.phoneModifiedTools.isEmpty)
        s.editLook("t") { $0.texture.grain = 0.4 }
        XCTAssertEqual(s.phoneModifiedTools, [.texture])
    }

    func testSampleFileFallsBackToFakeScene() {
        let model = AppModel(library: LookLibrary(directory: tempDir()), store: SessionStore(directory: tempDir()))
        let url = PhoneFlow.sampleFile(model: model)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    /// 手指離軌道越遠，滑桿越慢；24 點內不變，下限 0.1。
    func testSliderSensitivityFallsWithVerticalDistance() {
        XCTAssertEqual(LooksSlider.sensitivity(dy: 0), 1)
        XCTAssertEqual(LooksSlider.sensitivity(dy: -24), 1)
        XCTAssertEqual(LooksSlider.sensitivity(dy: -74), 0.5, accuracy: 0.001)
        XCTAssertEqual(LooksSlider.sensitivity(dy: 400), 0.1, accuracy: 0.001)
    }

    /// 診斷：模擬器上 Vision 前景遮罩是否可用。不可用時主體、背景鈕停用是預期行為（真機才有）。
    func testForegroundMaskAvailabilityOnThisDevice() {
        let ci = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 256, height: 256))
        guard let cg = CIContext().createCGImage(ci, from: ci.extent) else { return XCTFail("no image") }
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try VNImageRequestHandler(cgImage: cg).perform([request])
            print("VISION-FOREGROUND: ok")
        } catch {
            print("VISION-FOREGROUND: error \(error)")
        }
    }

    /// 27：單張加照片變批次，已調的旋鈕與復原紀錄都保留，工作階段還是同一個。
    func testAddingPhotosKeepsEditsAndHistory() {
        let lib = LookLibrary(directory: tempDir())
        let model = AppModel(library: lib, store: SessionStore(directory: tempDir()))
        let first = EditSession(urls: [URL(fileURLWithPath: "/tmp/a0.jpg")], library: lib)
        first.setKnob(.strength, 35)
        first.endEditing()
        model.session = first
        let dir = tempDir()
        let files = ["a1.jpg", "a2.jpg"].map { dir.appendingPathComponent($0) }
        for f in files { try? Data([0]).write(to: f) }
        model.addToSession(urls: files)
        let now = try! XCTUnwrap(model.session)
        XCTAssertTrue(now === first)
        XCTAssertEqual(now.photos.count, 3)
        XCTAssertTrue(now.isBatch)
        XCTAssertEqual(now.knob(.strength), 35, accuracy: 0.001)
        XCTAssertTrue(now.history.canUndo)
        now.undo()
        XCTAssertEqual(now.knob(.strength), 100, accuracy: 0.001)
    }

    // MARK: 新增 Look 的四條路（補測）

    private let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples").path

    private func sampleImage() -> SampleImage {
        let url = URL(fileURLWithPath: "\(samples)/photos/IMG_0046.HEIC")
        return SampleImage(image: CIImage(cgImage: PhotoLoader.thumbnail(url, edge: 480)!))
    }

    /// 用 `samples/references` 的參考圖建立「相近」：有結果、名稱不重複字。
    func testSimilarLookFromReferenceImage() async throws {
        let m = PhoneNewLookModel()
        let ref = URL(fileURLWithPath: "\(samples)/references/IMG_0446.JPG")
        await m.similar(url: ref, sample: sampleImage())
        XCTAssertNil(m.error)
        XCTAssertNotNil(m.look)
        XCTAssertNotNil(m.result)
        XCTAssertEqual(m.name, "相近")
        XCTAssertFalse(m.name.contains("相近 相近"))
    }

    func testPairedFitFromBeforeAfterPhotos() async throws {
        let m = PhoneNewLookModel()
        let photo = URL(fileURLWithPath: "\(samples)/photos/IMG_0046.HEIC")
        m.before = [photo]
        m.after = [photo]
        await m.paired(sample: sampleImage())
        XCTAssertNil(m.error)
        XCTAssertNotNil(m.look?.baseLUT)
        XCTAssertNotNil(m.report)
    }

    func testCubeImportAndBadCube() async throws {
        let dir = tempDir()
        var text = "TITLE \"id\"\nLUT_3D_SIZE 2\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { text += "\(r) \(g) \(b)\n" } } }
        let good = dir.appendingPathComponent("測試.cube")
        try text.write(to: good, atomically: true, encoding: .utf8)
        let m = PhoneNewLookModel()
        await m.cube(url: good, sample: sampleImage())
        XCTAssertNil(m.error)
        XCTAssertEqual(m.name, "測試")
        XCTAssertNotNil(m.look?.baseLUT)

        let bad = dir.appendingPathComponent("壞.cube")
        try "not a cube".write(to: bad, atomically: true, encoding: .utf8)
        await m.cube(url: bad, sample: sampleImage())
        XCTAssertNotNil(m.error)
        XCTAssertNil(m.look)
    }

    func testLookNamingAvoidsCollisions() {
        let lib = LookLibrary(directory: tempDir())
        let first = lib.builtins[0]
        XCTAssertEqual(lib.suggestedName(from: first), "\(first.name) 2")
        XCTAssertTrue(lib.suggestedName(from: nil, now: Date(timeIntervalSince1970: 0)).hasPrefix("Look "))
        var look = first.look
        look.id = UUID()
        look.name = "\(first.name) 2"
        try? lib.save(look)
        XCTAssertEqual(lib.suggestedName(from: first), "\(first.name) 3")
        let dup = try? lib.duplicate(look.id)
        XCTAssertEqual(dup?.name, "\(first.name) 2 副本")
        let dup2 = try? lib.duplicate(look.id)
        XCTAssertEqual(dup2?.name, "\(first.name) 2 副本 2")
    }

    // MARK: 第二輪複測（out/dogfood/independent-ios-2.md）

    /// #1：縮圖牆的格子在整面放得下時把可用高度吃滿；放不下時退回近正方形。
    func testWallCellsFillAvailableHeight() {
        // 兩個分組（1 張＋3 張）、可用 450 高、寬 402：2 欄放不下，改 3 欄，兩列把高度吃滿。
        let fit = PhoneWall.layout(available: 450, width: 402, sections: [1, 3], count: 4)
        XCTAssertEqual(fit.columns, 3)
        let used = fit.height * 2 + 2 * (44 + 14) + 14 + 8
        XCTAssertGreaterThan(used, 450 * 0.9, "格子只佔 \(Int(used / 450 * 100))%")
        XCTAssertLessThanOrEqual(used, 450 + 1)
        // 6 張一組：2 欄 3 列放得下就用 2 欄。
        XCTAssertEqual(PhoneWall.layout(available: 700, width: 402, sections: [6], count: 6).columns, 2)
        // 40 張：放不下，4 欄近正方形，靠捲動。
        let big = PhoneWall.layout(available: 450, width: 402, sections: [40], count: 40)
        XCTAssertEqual(big.columns, 4)
        XCTAssertEqual(big.height, (402 - 28 - 18) / 4, accuracy: 0.5)
    }

    /// #7：單張編輯時縮圖只畫小尺寸；回到縮圖牆（showWall）要重畫成牆的尺寸。
    func testThumbnailsAreRedrawnAtWallSizeWhenWallReturns() async throws {
        let dir = tempDir()
        var urls: [URL] = []
        for i in 0..<2 {
            let ctx = CGContext(data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(CGColor(red: CGFloat(i), green: 0.5, blue: 0.3, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
            let url = dir.appendingPathComponent("p\(i).png")
            try ThumbnailCodec.png(ctx.makeImage()!)!.write(to: url)
            urls.append(url)
        }
        let s = EditSession(urls: urls, library: LookLibrary(directory: tempDir()))
        for e in s.photos { e.status = .ready }
        let id = s.photos[0].id
        func width() async -> Int {
            for _ in 0..<100 {
                if let w = s.preview.thumbs[id]?.width { return w }
                try? await Task.sleep(for: .milliseconds(50))
            }
            return 0
        }
        let small = await width()
        XCTAssertGreaterThan(small, 0, "縮圖沒畫出來")
        XCTAssertLessThanOrEqual(small, 200)
        s.showWall = true
        var big = small
        for _ in 0..<100 where big <= 200 {
            try? await Task.sleep(for: .milliseconds(50))
            big = s.preview.thumbs[id]?.width ?? 0
        }
        XCTAssertGreaterThan(big, 300, "回到縮圖牆後縮圖仍是 \(big) 像素寬")
    }

    /// #8：啟動畫面用深色底（不是預設的白）。
    func testLaunchScreenUsesDarkBackground() throws {
        let launch = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        let name = try XCTUnwrap(launch["UIColorName"] as? String, "UILaunchScreen 沒指定底色")
        let color = try XCTUnwrap(UIColor(named: name, in: Bundle.main, compatibleWith: nil), "找不到顏色 \(name)")
        var r: CGFloat = 1
        color.getRed(&r, green: nil, blue: nil, alpha: nil)
        XCTAssertLessThan(r, 0.15, "啟動畫面底色不夠暗：\(r)")
    }
}
