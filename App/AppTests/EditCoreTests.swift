import XCTest
import UniformTypeIdentifiers
import ImageIO
import CoreImage
import LooksEngine
@testable import Looks

@MainActor
final class EditCoreTests: XCTestCase {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func session(photos n: Int = 3) -> EditSession {
        let lib = LookLibrary(directory: tempDir())
        let urls = (0..<n).map { URL(fileURLWithPath: "/tmp/p\($0).jpg") }
        return EditSession(urls: urls, library: lib)
    }

    /// 回歸：單張的存檔頁用縮圖格（固定 4:3 裁切、小縮圖放大），照片被裁又糊。單張要顯示整張預覽。
    func testExportOverviewShowsWholePhotoForSinglePhoto() {
        XCTAssertEqual(ExportLayout(photoCount: 1), .single)
        XCTAssertEqual(ExportLayout(photoCount: 3), .grid(tile: 300))
        XCTAssertEqual(ExportLayout(photoCount: 12), .grid(tile: 160))
    }

    func testUndoRedoCoalescesDrag() {
        let s = session()
        for v in stride(from: 0.1, through: 0.5, by: 0.1) { s.editLook("x") { $0.basic.exposure = v } }
        XCTAssertEqual(s.state.look.basic.exposure, 0.5, accuracy: 1e-9)
        s.undo()
        XCTAssertEqual(s.state.look.basic.exposure, 0)
        XCTAssertFalse(s.history.canUndo)
        s.redo()
        XCTAssertEqual(s.state.look.basic.exposure, 0.5, accuracy: 1e-9)
    }

    /// 回歸：獨立測試發現一次慢速拖曳（中途停超過 0.8 秒）被切成很多步。
    func testSlowDragWithPausesIsOneUndoStep() {
        let s = session()
        var t = Date()
        s.now = { t }
        s.editingChanged(true)
        for v in stride(from: 0.1, through: 0.5, by: 0.1) {
            t = t.addingTimeInterval(2)
            s.editLook("x") { $0.basic.exposure = v }
        }
        s.editingChanged(false)
        XCTAssertEqual(s.history.undoStack.count, 1)
        s.undo()
        XCTAssertEqual(s.state.look.basic.exposure, 0)
        XCTAssertFalse(s.history.canUndo)
    }

    /// 沒有按著控制項（鍵盤、無障礙調整）時，停頓超過 0.8 秒仍是新的一步。
    func testPausedEditsWithoutGestureStaySeparate() {
        let s = session()
        var t = Date()
        s.now = { t }
        for v in [0.1, 0.2] {
            t = t.addingTimeInterval(2)
            s.editLook("x") { $0.basic.exposure = v }
        }
        XCTAssertEqual(s.history.undoStack.count, 2)
    }

    func testUndoDepthAtLeast50() {
        let s = session()
        for i in 1...60 { s.edit { $0.look.basic.contrast = Double(i) / 100 }; s.endEditing() }
        for _ in 0..<60 { s.undo() }
        XCTAssertEqual(s.state.look.basic.contrast, 0, accuracy: 1e-9)
    }

    func testDeltaSurvivesBatchStrengthChange() {
        let s = session()
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.setKnob(.strength, 60)
        XCTAssertEqual(s.state.effectiveApplication(for: id).strength, 0.6, accuracy: 1e-9)
        s.scope = .all
        s.setKnob(.strength, 80)
        let delta = s.state.deltas[id]!.application.strength
        XCTAssertEqual(delta, -0.4, accuracy: 1e-9)
        XCTAssertEqual(s.state.effectiveApplication(for: id).strength, 0.4, accuracy: 1e-9)
        XCTAssertEqual(s.state.effectiveApplication(for: s.photos[0].id).strength, 0.8, accuracy: 1e-9)
    }

    func testScopePersistsWhenSwitchingPhoto() {
        let s = session()
        s.scope = .this
        s.select(s.photos[2].id)
        XCTAssertEqual(s.scope, .this)
        XCTAssertEqual(s.targetIDs, [s.photos[2].id])
    }

    func testScopeIsIgnoredForSinglePhoto() {
        let s = session(photos: 1)
        s.scope = .this
        XCTAssertNil(s.targetIDs)
        s.editLook("x") { $0.basic.exposure = 0.4 }
        XCTAssertEqual(s.state.look.basic.exposure, 0.4, accuracy: 1e-9)
    }

    // MARK: 這張／全部

    func testThisScopePickLookChangesOnlyThatPhoto() throws {
        let s = session()
        let batchItem = s.library.builtins[0]
        let otherItem = s.library.builtins[1]
        s.applyLook(batchItem)
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.applyLook(otherItem)
        XCTAssertEqual(s.state.look.id, batchItem.id)
        XCTAssertEqual(s.state.lookSourceID, batchItem.id)
        XCTAssertEqual(s.state.look(for: id).id, otherItem.id)
        XCTAssertEqual(s.state.look(for: s.photos[0].id).id, batchItem.id)
        XCTAssertEqual(s.activeSourceID, otherItem.id)
        XCTAssertFalse(s.lookModified)
        // 整批再換 Look：脫離的那張不跟。
        s.scope = .all
        s.applyLook(s.library.builtins[2])
        XCTAssertEqual(s.state.look(for: id).id, otherItem.id)
        XCTAssertEqual(s.state.look(for: s.photos[0].id).id, s.library.builtins[2].id)
        // 清除後跟回整批。
        s.clearDelta([id])
        XCTAssertEqual(s.state.look(for: id).id, s.library.builtins[2].id)
        XCTAssertFalse(s.isEdited(id))
    }

    func testThisScopeToolEditShowsEffectiveValuesAndFollowsOtherSections() {
        let s = session()
        s.editLook("a") { $0.basic.exposure = 0.3; $0.texture.grain = 0.2 }
        s.endEditing()
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        XCTAssertEqual(s.activeLook.basic.exposure, 0.3, accuracy: 1e-9)   // 面板數值＝這張實際生效的值
        s.editLook("b") { $0.basic.contrast = 0.5 }
        s.endEditing()
        XCTAssertEqual(s.activeLook.basic.exposure, 0.3, accuracy: 1e-9)
        XCTAssertEqual(s.activeLook.basic.contrast, 0.5, accuracy: 1e-9)
        XCTAssertEqual(s.state.look.basic.contrast, 0)                      // 整批不動
        XCTAssertEqual(s.state.look(for: s.photos[0].id).basic.contrast, 0)
        // 整批後續改別的工具，仍套到這張。
        s.scope = .all
        s.editLook("c") { $0.texture.grain = 0.6 }
        s.endEditing()
        XCTAssertEqual(s.state.look(for: id).texture.grain, 0.6, accuracy: 1e-9)
        XCTAssertEqual(s.state.look(for: id).basic.contrast, 0.5, accuracy: 1e-9)
        // 換到沒有差異的那張：面板顯示整批值。
        s.scope = .this
        s.select(s.photos[0].id)
        XCTAssertEqual(s.activeLook.basic.contrast, 0)
        // 回到有差異那張：面板顯示它的值。
        s.select(id)
        XCTAssertEqual(s.activeLook.basic.contrast, 0.5, accuracy: 1e-9)
    }

    /// 單張差異逐參數：單張只記動過的那根，整批之後改同一區塊的其他參數仍套到這張。
    func testThisScopeOverrideIsPerParameter() {
        let s = session()
        s.editLook("a") { $0.basic.exposure = 0.3 }
        s.endEditing()
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.editLook("b") { $0.basic.exposure = 0.8 }
        s.endEditing()
        XCTAssertEqual(s.state.overrides[id]?.numbers, ["basic.exposure": 0.8])
        s.scope = .all
        s.editLook("c") { $0.basic.contrast = 0.5; $0.mixer.red.hue = 0.2 }
        s.endEditing()
        let look = s.state.look(for: id)
        XCTAssertEqual(look.basic.exposure, 0.8, accuracy: 1e-9)    // 這張自己動過的
        XCTAssertEqual(look.basic.contrast, 0.5, accuracy: 1e-9)    // 同一區塊沒動過的跟整批
        XCTAssertEqual(look.mixer.red.hue, 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.state.look(for: s.photos[0].id).basic.exposure, 0.3, accuracy: 1e-9)
    }

    func testThisScopeCurveOverrideIsPerChannel() {
        let s = session()
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        let pts = [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.5, y: 0.6), CurvePoint(x: 1, y: 1)]
        s.editLook("a") { $0.curves.red = pts }
        s.endEditing()
        XCTAssertEqual(s.state.overrides[id]?.curves.keys.sorted(), ["red"])
        s.scope = .all
        s.editLook("b") { $0.curves.blue = pts }
        s.endEditing()
        XCTAssertEqual(s.state.look(for: id).curves.red, pts)
        XCTAssertEqual(s.state.look(for: id).curves.blue, pts)
        XCTAssertTrue(s.state.look(for: s.photos[0].id).curves.red.isEmpty)
    }

    func testLegacyBlockOverrideDecodesToParameters() throws {
        var basic = BasicAdjustments()
        basic.exposure = 0.4
        let json = #"{"basic":\#(String(data: try JSONEncoder().encode(basic), encoding: .utf8)!)}"#
        let o = try JSONDecoder().decode(LookOverride.self, from: Data(json.utf8))
        var batch = Look.neutral
        batch.basic.contrast = 0.3
        let out = o.resolve(batch)
        XCTAssertEqual(out.basic.exposure, 0.4, accuracy: 1e-9)
        XCTAssertEqual(out.basic.contrast, 0, accuracy: 1e-9)   // 舊版整塊覆寫，行為不變
        let back = try JSONDecoder().decode(LookOverride.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(back, o)
    }

    func testEveryNumericLookParameterIsRegistered() throws {
        // 以 JSON 數出 Look 裡的數值葉節點（不含 curves、masks、baseLUT），應該和登記表一樣多。
        let data = try JSONEncoder().encode(Look.neutral)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        func leaves(_ v: Any) -> Int {
            if let d = v as? [String: Any] { return d.values.map(leaves).reduce(0, +) }
            return v is NSNumber ? 1 : 0
        }
        let blocks = ["basic", "mixer", "grading", "texture"]
        XCTAssertEqual(blocks.map { leaves(root[$0] as Any) }.reduce(0, +), LookParams.numbers.count)
    }

    func testThisScopeEditBackToBatchValueDropsOverride() {
        let s = session()
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.editLook("a") { $0.basic.exposure = 0.3 }
        XCTAssertTrue(s.isEdited(id))
        s.editLook("a") { $0.basic.exposure = 0 }
        XCTAssertFalse(s.isEdited(id))
    }

    func testThisScopeKnobAndLookEditsAreSeparateSources() {
        let s = session()
        s.applyLook(s.library.builtins[0])
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.setKnob(.strength, 40)
        XCTAssertEqual(s.state.effectiveApplication(for: id).strength, 0.4, accuracy: 1e-9)
        XCTAssertEqual(s.knob(.strength), 40, accuracy: 1e-9)
        s.select(s.photos[0].id)
        XCTAssertEqual(s.knob(.strength), 100, accuracy: 1e-9)
    }

    func testMultiSelectionTargetsAllSelected() {
        let s = session()
        s.showWall = true
        s.selection = [s.photos[0].id, s.photos[2].id]
        XCTAssertEqual(s.scope, .this)
        s.editLook("a") { $0.basic.exposure = 0.2 }
        XCTAssertTrue(s.isEdited(s.photos[0].id))
        XCTAssertTrue(s.isEdited(s.photos[2].id))
        XCTAssertFalse(s.isEdited(s.photos[1].id))
    }

    func testOverridesRoundTripAndOldSnapshotsDecode() throws {
        let s = session()
        s.scope = .this
        s.editLook("a") { $0.basic.vibrance = 0.3 }
        let data = try JSONEncoder().encode(s.state)
        let back = try JSONDecoder().decode(EditState.self, from: data)
        XCTAssertEqual(back, s.state)
        let old = #"{"corrections":[],"deltas":[],"look":\#(String(data: try JSONEncoder().encode(Look.neutral), encoding: .utf8)!),"application":{"strength":1,"warmth":0,"brightness":0},"groups":[]}"#
        let decoded = try JSONDecoder().decode(EditState.self, from: Data(old.utf8))
        XCTAssertTrue(decoded.overrides.isEmpty)
    }

    func testExportUsesPerPhotoOverride() {
        let s = session()
        for e in s.photos { e.status = .ready }
        let id = s.photos[1].id
        s.select(id)
        s.scope = .this
        s.applyLook(s.library.builtins[1])
        let job = s.makeExportJob(directory: tempDir())
        XCTAssertEqual(job.items[1].params.look.id, s.library.builtins[1].id)
        XCTAssertEqual(job.items[0].params.look.id, s.state.look.id)
    }

    // MARK: 存檔狀態

    func testExportBecomesStaleAfterAnyOutputChange() {
        let s = session()
        for e in s.photos { e.status = .ready }
        s.export = s.makeExportJob(directory: tempDir())
        XCTAssertNotNil(s.currentExport)
        XCTAssertFalse(s.exportIsStale)
        s.applyLook(s.library.builtins[3])
        XCTAssertNil(s.currentExport)
        XCTAssertTrue(s.exportIsStale)
        s.undo()
        XCTAssertNotNil(s.currentExport)   // 改回去就又一致
        s.setKnob(.warmth, 20)
        XCTAssertTrue(s.exportIsStale)
        s.export = s.makeExportJob(directory: tempDir())
        XCTAssertFalse(s.exportIsStale)
        s.scope = .this
        s.editLook("x") { $0.curves.luma = [CurvePoint(x: 0.5, y: 0.6)] }
        XCTAssertTrue(s.exportIsStale)
    }

    private func writeJPEG(_ url: URL) throws {
        let ctx = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.4, green: 0.5, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func exportSession(count: Int = 3) throws -> (EditSession, src: URL, out: URL) {
        let src = tempDir(), out = tempDir()
        let urls = try (0..<count).map { i -> URL in
            let u = src.appendingPathComponent("p\(i).jpg")
            try writeJPEG(u)
            return u
        }
        let s = EditSession(urls: urls, library: LookLibrary(directory: tempDir()))
        for e in s.photos { e.status = .ready }
        return (s, src, out)
    }

    private func waitUntilStopped(_ job: ExportJob) async throws {
        for _ in 0..<400 {
            if !job.isRunning && (job.doneCount > 0 || job.wasCancelled || !job.failedIDs.isEmpty) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private func visibleFiles(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
    }

    /// 取消存檔：目的地裡原有的檔案原封不動，沒有任何新檔、暫存檔；狀態全部回到待存。
    func testCancelExportLeavesDestinationUntouched() async throws {
        let (s, _, out) = try exportSession()
        let job = s.makeExportJob(directory: out)
        let old = job.items[0].output
        try Data("old".utf8).write(to: old)
        var finished = 0
        job.afterItem = { _ in
            finished += 1
            if finished == 2 { job.stop() }
        }
        job.start()
        try await waitUntilStopped(job)
        XCTAssertFalse(job.isRunning)
        XCTAssertEqual(try Data(contentsOf: old), Data("old".utf8), "原有的檔案不能被動到")
        XCTAssertEqual(visibleFiles(out), [old.lastPathComponent], "不能留下新檔或暫存資料夾")
        XCTAssertTrue(job.items.allSatisfy { job.statuses[$0.id] == .pending })
        XCTAssertFalse(job.isFinished)
    }

    /// 整批成功：才一次換進正式檔名，舊檔被替換，暫存資料夾清掉。
    func testExportReplacesExistingFilesOnlyAfterEverythingSucceeded() async throws {
        let (s, _, out) = try exportSession()
        let job = s.makeExportJob(directory: out)
        let old = job.items[0].output
        try Data("old".utf8).write(to: old)
        var oldDuringRun: Data?
        job.beforeCommit = { oldDuringRun = try? Data(contentsOf: old) }
        job.start()
        for _ in 0..<400 where !job.isFinished { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(job.isFinished)
        XCTAssertEqual(oldDuringRun, Data("old".utf8), "寫完每一張之前，舊檔都還在")
        XCTAssertGreaterThan(try Data(contentsOf: old).count, 3, "成功後舊檔被換成新輸出")
        XCTAssertEqual(visibleFiles(out), job.items.map { $0.output.lastPathComponent }.sorted())
    }

    /// 有一張失敗：不換任何檔（舊檔不動）；修好後重試，整批才一起換。
    func testFailedItemBlocksCommitUntilRetrySucceeds() async throws {
        let (s, src, out) = try exportSession()
        let job = s.makeExportJob(directory: out)
        let old = job.items[0].output
        try Data("old".utf8).write(to: old)
        let victim = src.appendingPathComponent("p1.jpg")
        let backup = src.appendingPathComponent("p1.bak")
        try FileManager.default.moveItem(at: victim, to: backup)
        job.start()
        try await waitUntilStopped(job)
        XCTAssertEqual(job.failedIDs.count, 1)
        XCTAssertEqual(try Data(contentsOf: old), Data("old".utf8), "有失敗時舊檔不動")
        XCTAssertFalse(job.isFinished)
        try FileManager.default.moveItem(at: backup, to: victim)
        job.retryFailed()
        for _ in 0..<400 where !job.isFinished { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(job.isFinished)
        XCTAssertGreaterThan(try Data(contentsOf: old).count, 3)
        XCTAssertEqual(visibleFiles(out), job.items.map { $0.output.lastPathComponent }.sorted())
    }

    func testChosenExportFolderIsRemembered() {
        let s = session()
        for e in s.photos { e.status = .ready }
        let dir = tempDir()
        s.beginExport(directory: dir) { $0.authorize = { false } }
        XCTAssertEqual(s.exportDirectory, dir)
        s.beginExport { $0.authorize = { false } }
        XCTAssertTrue(s.export!.items.allSatisfy { $0.output.deletingLastPathComponent().path == dir.path })
    }

    /// 第 3 張沒把握（confidence 低），其餘有把握。
    private func reviewSession() -> EditSession {
        let s = session()
        for e in s.photos { e.status = .ready; e.auto.confidence = 1 }
        s.photos[2].auto.confidence = 0
        return s
    }

    func testStartsAtFirstReviewPhoto() {
        let s = reviewSession()
        s.reviewed.insert(s.photos[0].id)   // 停在第一張超過 1.2 秒也算「還沒動」
        s.startAtFirstReviewPhoto()
        XCTAssertEqual(s.currentID, s.photos[2].id)
        s.select(s.photos[0].id)
        s.startAtFirstReviewPhoto()          // 只做第一次
        XCTAssertEqual(s.currentID, s.photos[0].id)
    }

    func testDoesNotStealSelectionAfterUserPicked() {
        let s = reviewSession()
        s.select(s.photos[1].id)
        s.startAtFirstReviewPhoto()
        XCTAssertEqual(s.currentID, s.photos[1].id)
    }

    func testGroupTimeRange() {
        let tz = TimeZone(secondsFromGMT: 0)!
        let t0 = 1_700_000_000.0   // 2023-11-14 22:13:20 UTC
        XCTAssertEqual(EditSession.timeRange([t0], timeZone: tz), "22:13")
        XCTAssertEqual(EditSession.timeRange([t0, t0 + 3000], timeZone: tz), "22:13–23:03")
        XCTAssertEqual(EditSession.timeRange([t0, t0 + 86_400], timeZone: tz), "11/14 22:13–11/15 22:13")
        XCTAssertNil(EditSession.timeRange([], timeZone: tz))
    }

    func testReExportKeepsSameOutputNames() {
        let s = session()
        for e in s.photos { e.status = .ready }
        let dir = tempDir()
        let a = s.makeExportJob(directory: dir).items.map(\.output)
        s.applyLook(s.library.builtins[0])
        let b = s.makeExportJob(directory: dir).items.map(\.output)
        XCTAssertEqual(a, b)
    }

    func testBuiltinLooksComeFromEngine() {
        let lib = LookLibrary(directory: tempDir())
        XCTAssertEqual(lib.builtins.map(\.name), BuiltinLooks.all.map(\.name))
        XCTAssertTrue(lib.builtins.allSatisfy(\.isBuiltin))
    }

    func testGroupStrengthFormula() {
        let s = session(photos: 4)
        let ids = s.photos.map(\.id)
        s.replaceState {
            $0.groups = [PhotoGroup(label: "白天", photoIDs: [ids[0], ids[1]], strengthScale: 1),
                         PhotoGroup(label: "夜", photoIDs: [ids[2], ids[3]], strengthScale: 0.5)]
            $0.application = LookApplication(strength: 0.8, warmth: 0.4, brightness: -0.2)
        }
        let a = s.state.application(for: ids[2])
        XCTAssertEqual(a.strength, 0.4, accuracy: 1e-9)
        XCTAssertEqual(a.warmth, 0.2, accuracy: 1e-9)
        XCTAssertEqual(s.state.application(for: ids[0]).strength, 0.8, accuracy: 1e-9)
        s.setGroupStrength(1, 0.25)
        XCTAssertEqual(s.state.application(for: ids[3]).strength, 0.2, accuracy: 1e-9)
    }

    /// 黑白 Look 的強度由引擎處理（強度低於 100% 仍保持黑白），App 不再特例。
    func testGroupStrengthAppliesToEveryLook() throws {
        let s = session(photos: 2)
        let ids = s.photos.map(\.id)
        let ink = try XCTUnwrap(s.library.builtins.first { $0.name == "墨影" })
        s.replaceState { $0.groups = [PhotoGroup(label: "黃昏", photoIDs: ids, strengthScale: 0.66)] }
        s.applyLook(ink)
        XCTAssertEqual(s.state.application(for: ids[0]).strength, 0.66, accuracy: 1e-9)
    }

    func testBuiltinNamesAreTheEngineSix() {
        let names = Set(session().library.builtins.map(\.name))
        XCTAssertEqual(names, ["清透", "林蔭", "藍調", "霧面", "暮色", "墨影"])
    }

    /// 內建的不該存成使用者檔案：庫載入時清掉誤存的副本。
    func testLibraryDropsStoredCopiesOfBuiltins() throws {
        let dir = tempDir()
        try LookFile.write(BuiltinLooks.all[0], to: dir.appendingPathComponent("\(BuiltinLooks.all[0].id.uuidString).look"))
        var mine = Look(name: "我的")
        mine.basic.exposure = 0.2
        try LookFile.write(mine, to: dir.appendingPathComponent("\(mine.id.uuidString).look"))
        let lib = LookLibrary(directory: dir)
        XCTAssertEqual(lib.custom.map(\.name), ["我的"])
        XCTAssertEqual(lib.all.count, 7)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)
    }

    /// 舊工作階段指著已不存在的 Look：來源清掉，Look 內容留著。
    func testRestoreDropsUnknownLookSource() throws {
        var state = EditState()
        state.look.basic.exposure = 0.3
        state.lookSourceID = UUID()
        let gone = UUID()
        state.overrides[UUID()] = LookOverride(whole: Look(name: "x"), wholeSourceID: gone)
        let cleaned = state.droppingUnknownSources { _ in false }
        XCTAssertNil(cleaned.lookSourceID)
        XCTAssertEqual(cleaned.look.basic.exposure, 0.3, accuracy: 1e-9)
        XCTAssertNil(cleaned.overrides.values.first?.wholeSourceID)
    }

    func testAddPhotosKeepsStateAndHistory() throws {
        let s = session(photos: 2)
        s.setKnob(.warmth, 30)
        s.endEditing()
        let dir = tempDir()
        let file = dir.appendingPathComponent("new.jpg")
        try Data([0]).write(to: file)
        s.addPhotos([file, file, s.photos[0].url])   // 重複與已有的不加
        XCTAssertEqual(s.photos.count, 3)
        XCTAssertEqual(s.state.application.warmth, 0.3, accuracy: 1e-9)
        XCTAssertTrue(s.history.canUndo)
    }

    /// 光線與遮罩改的是這張照片（第一段），不管「全部｜這張」選哪個；換 Look 也不會被帶走。
    func testLightAndMasksBelongToThePhoto() {
        let s = session()
        let a = s.photos[0].id, b = s.photos[1].id
        s.currentID = a
        s.scope = .all
        s.bindPhoto(\.tone.value.shadows, scale: 100, key: "陰影").wrappedValue = 40
        s.editMasks("mask.add") { $0.masks.append(MaskAdjustment(kind: .radial)) }
        XCTAssertEqual(s.correction(a).tone.value.shadows, 0.4, accuracy: 1e-9)
        XCTAssertEqual(s.correction(b).tone.value.shadows, 0)
        XCTAssertEqual(s.correction(a).masks.count, 1)
        XCTAssertTrue(s.correction(b).masks.isEmpty)
        XCTAssertTrue(s.state.look.masks.isEmpty && !s.state.look.hasLight)
        s.applyLook(s.library.builtins[1])
        XCTAssertEqual(s.correction(a).tone.value.shadows, 0.4, accuracy: 1e-9)
        XCTAssertEqual(s.correction(a).masks.count, 1)
    }

    /// 舊存檔：整批 Look 的光線換算成曲線、遮罩搬到每張；單張例外的光線搬到那一張。
    func testOldSessionMovesLightOutOfTheLook() throws {
        let a = UUID(), b = UUID()
        var state = EditState()
        state.corrections = [a: .neutral, b: .neutral]
        state.look.basic.shadows = 0.4
        state.look.basic.vibrance = 0.2
        state.look.masks = [MaskAdjustment(kind: .radial)]
        var o = LookOverride()
        o.numbers = ["basic.exposure": 0.25, "basic.vibrance": 0.5]
        state.overrides[b] = o
        let back = try JSONDecoder().decode(EditState.self, from: JSONEncoder().encode(state))
        XCTAssertFalse(back.look.hasLight)
        XCTAssertFalse(back.look.curves.luma.isEmpty)
        XCTAssertEqual(back.look.basic.vibrance, 0.2)
        XCTAssertTrue(back.look.masks.isEmpty)
        XCTAssertEqual(back.corrections[a]?.masks.count, 1)
        XCTAssertEqual(back.corrections[b]?.exposure.value ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(back.overrides[b]?.numbers, ["basic.vibrance": 0.5])
    }

    func testLookLibraryRoundTrip() throws {
        let dir = tempDir()
        let lib = LookLibrary(directory: dir)
        XCTAssertEqual(lib.builtins.count, 6)
        var look = Look(name: "我的")
        look.basic.vibrance = 0.3
        try lib.save(look)
        try lib.rename(look.id, to: "改名")
        let dup = try lib.duplicate(look.id)
        let reloaded = LookLibrary(directory: dir)
        XCTAssertEqual(Set(reloaded.custom.map(\.name)), ["改名", "改名 副本"])
        XCTAssertEqual(reloaded.item(look.id)?.look.basic.vibrance ?? 0, 0.3, accuracy: 1e-9)
        try reloaded.delete(dup.id)
        XCTAssertEqual(LookLibrary(directory: dir).custom.count, 1)
        XCTAssertThrowsError(try reloaded.delete(BuiltinLooks.all[0].id))
        XCTAssertThrowsError(try reloaded.save(BuiltinLooks.all[0]))
    }

    func testExportNaming() {
        var taken = Set<URL>()
        let a = ExportNaming.outputURL(for: URL(fileURLWithPath: "/x/IMG_1.HEIC"), taken: &taken)
        XCTAssertEqual(a.path, "/x/Looks/IMG_1-looks.heic")
        let b = ExportNaming.outputURL(for: URL(fileURLWithPath: "/x/IMG_1.jpg"), taken: &taken)
        XCTAssertEqual(b.path, "/x/Looks/IMG_1-looks-2.heic")
    }

    func testSessionRestore() throws {
        let s = session()
        s.setKnob(.warmth, 30)
        s.step = .look
        let dir = tempDir()
        let store = SessionStore(directory: dir.appendingPathComponent("sessions"))
        // 照片檔不存在時 read() 會濾掉；先建出檔案。
        let files = (0..<3).map { dir.appendingPathComponent("p\($0).jpg") }
        for f in files { try Data([0]).write(to: f) }
        let s2 = EditSession(urls: files, library: s.library)
        s2.setKnob(.warmth, 30)
        s2.step = .look
        try store.write(s2.snapshot())
        let snap = try XCTUnwrap(store.readAll().first)
        let r = EditSession.restore(snap, library: s.library, store: store)
        XCTAssertEqual(r.step, .look)
        XCTAssertEqual(r.state.application.warmth, 0.3, accuracy: 1e-9)
        XCTAssertEqual(r.photos.map(\.id), s2.photos.map(\.id))
    }

    /// 回歸：再選一批照片時，舊的未完成不能無聲消失。保留多個，滿了才問，確認後只擠掉最舊的。
    func testUnfinishedKeepsSeveralAndAsksBeforeEvicting() {
        let dir = tempDir()
        let store = SessionStore(directory: dir.appendingPathComponent("sessions"))
        let model = AppModel(library: LookLibrary(directory: tempDir()), store: store)
        func photo(_ n: Int) -> URL {
            let u = dir.appendingPathComponent("p\(n).jpg")
            try? Data([0]).write(to: u)
            return u
        }
        for i in 0..<SessionStore.limit {
            model.open(urls: [photo(i)])
            model.session?.now = { Date(timeIntervalSince1970: Double(1000 + i)) }
            model.closeSession()
        }
        XCTAssertEqual(model.unfinished.count, SessionStore.limit)
        XCTAssertEqual(model.unfinished.first?.photos.first?.path, photo(SessionStore.limit - 1).path)

        model.open(urls: [photo(9)])
        XCTAssertNil(model.session)
        XCTAssertNotNil(model.pendingOpen)
        XCTAssertEqual(store.readAll().count, SessionStore.limit)

        model.cancelPendingOpen()
        XCTAssertEqual(store.readAll().count, SessionStore.limit)

        model.open(urls: [photo(9)])
        model.confirmPendingOpen()
        XCTAssertNotNil(model.session)
        model.session?.saveNow()
        let paths = store.readAll().flatMap { $0.photos.map(\.path) }
        XCTAssertEqual(paths.count, SessionStore.limit)
        XCTAssertFalse(paths.contains(photo(0).path))
        XCTAssertTrue(paths.contains(photo(9).path))
    }

    /// 存完的工作階段不再寫回「未完成」，包含離開時的最後一次存檔。
    func testFinishedExportDoesNotResurrect() {
        let dir = tempDir()
        let store = SessionStore(directory: dir.appendingPathComponent("sessions"))
        let model = AppModel(library: LookLibrary(directory: tempDir()), store: store)
        let u = dir.appendingPathComponent("a.jpg")
        try? Data([0]).write(to: u)
        model.open(urls: [u])
        model.session?.saveNow()
        XCTAssertEqual(store.readAll().count, 1)
        model.finishedExport()
        model.closeSession()
        XCTAssertTrue(store.readAll().isEmpty)
        XCTAssertTrue(model.unfinished.isEmpty)
    }

    /// #9：色帶疊層——範圍內透明、範圍外是這張照片的灰階，邊界乾脆。
    func testBandOverlayGraysOutsideAndKeepsInsideClear() throws {
        let w = 20, h = 4
        let base = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.2)).cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        let left = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: 0, width: w / 2, height: h))
        let right = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: w / 2, y: 0, width: w / 2, height: h))
        let weight = right.composited(over: left)
        let ctx = CIContext(options: [.workingColorSpace: NSNull()])
        let image = try XCTUnwrap(OverlayBuilder.make(weight: weight, context: ctx, tint: false, grayOf: base))
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cg = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        cg.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        XCTAssertEqual(px[2 * 4 + 3], 0, "範圍內該透明")
        let out = px[(w - 2) * 4 ..< (w - 2) * 4 + 4]
        XCTAssertEqual(out[out.startIndex + 3], 255, "範圍外該不透明")
        XCTAssertEqual(out[out.startIndex], out[out.startIndex + 1], "範圍外該是灰階")
        XCTAssertEqual(out[out.startIndex + 1], out[out.startIndex + 2])
        XCTAssertGreaterThan(out[out.startIndex], 0, "灰階不該是黑")
    }

    // MARK: 拖動時照片不疊警示

    /// 拖滑桿時照片上不該出現過曝／死黑的紅藍色塊：使用者要邊拉邊看結果。
    func testDraggingDoesNotCoverPhotoWithClippingWarning() {
        let s = session()
        s.step = .look
        s.editingChanged(true)
        s.editLook("look.曝光") { $0.basic.exposure = 1.5 }
        XCTAssertEqual(s.overlayKind, .none)
        s.editingChanged(false)
    }

    /// 拖混色、色環滑桿或在照片上拖時，範圍疊層不蓋照片；選色帶（不是拖動）才亮起。
    func testAreaOverlayOnlyWhenNotDragging() {
        let s = session()
        s.step = .look
        s.tool = .mixer
        s.editingChanged(true)
        s.pulseArea()
        XCTAssertEqual(s.overlayKind, .none, "拖動中不疊範圍")
        s.editingChanged(false)
        s.pulseArea()
        XCTAssertNotEqual(s.overlayKind, .none, "放開後選色帶仍要亮起")
    }

    /// 開始拖動時，先前還亮著的範圍疊層立刻收掉。
    func testStartingDragHidesAreaOverlay() {
        let s = session()
        s.step = .look
        s.tool = .mixer
        s.pulseArea(hold: .seconds(5))
        XCTAssertNotEqual(s.overlayKind, .none)
        s.editingChanged(true)
        XCTAssertEqual(s.overlayKind, .none)
        s.editingChanged(false)
    }

    /// 過曝比例：純白、純黑算，中間灰不算。
    func testClippedFractionCountsOnlyPureWhiteAndBlack() throws {
        let w = 10, h = 2
        var px = [UInt8](repeating: 128, count: w * h * 4)
        for x in 0..<3 { for c in 0..<3 { px[x * 4 + c] = 255 } }          // 第一列前 3 格純白
        for x in 0..<2 { for c in 0..<3 { px[(w + x) * 4 + c] = 0 } }      // 第二列前 2 格純黑
        for i in 0..<(w * h) { px[i * 4 + 3] = 255 }
        let cg = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        XCTAssertEqual(ClippingMeter.fraction(cg), 0.25, accuracy: 0.001)
    }

    /// 放開後只在這次拖動「多出」明顯過曝／死黑時才提示；原本就有的太陽、黑輪胎不提示。
    func testReleaseWarnsOnlyWhenClippingGrew() {
        XCTAssertFalse(ClippingMeter.grewEnough(before: 0.05, after: 0.051))
        XCTAssertTrue(ClippingMeter.grewEnough(before: 0.05, after: 0.06))
        XCTAssertFalse(ClippingMeter.grewEnough(before: 0.05, after: 0.01))
    }

    /// 每個工具參數都有一行說明，而且夠短（一行放得下）。
    func testEveryParameterHasShortHelp() {
        let names = ["曝光", "對比", "亮部", "陰影", "白色", "黑色", "色溫", "色調", "鮮豔度", "飽和度",
                     "顆粒", "暗角", "清晰度", "去霧", "角度", "羽化", "大小", "平衡"]
        for n in names { XCTAssertNotNil(HelpText.param[n], n) }
        let all = Array(HelpText.param.values) + Array(HelpText.mixer.values) + Array(HelpText.knob.values)
            + Array(HelpText.correction.values) + Array(HelpText.mask.values)
            + [HelpText.wheel, HelpText.wheelLuminance, HelpText.curves]
        for t in all { XCTAssertLessThanOrEqual(t.count, 20, t) }
        XCTAssertEqual(HelpText.mask.count, 5)
    }
}

/// 找風格：挑方向、環形對照收斂、上一步、套用只動 Look。
@MainActor
final class StyleExplorerFlowTests: XCTestCase {
    func testPickRefineBackAndCommit() throws {
        let image = CIImage(color: CIColor(red: 0.5, green: 0.4, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        let base = Look.neutral
        let m = StyleExplorerModel(photoID: UUID(), base: base, input: image, masks: .none,
                                   params: RenderParams(correction: .neutral, look: base))
        XCTAssertEqual(m.stage, .directions)
        XCTAssertEqual(m.cells.count, 9)
        XCTAssertEqual(m.cells[4].vector, .zero)
        let film = try XCTUnwrap(m.cells.first { $0.name == "暖調底片" })
        m.pick(film)
        XCTAssertEqual(m.stage, .ring)
        XCTAssertEqual(m.vector, film.vector)
        XCTAssertEqual(m.directionName, "暖調底片")
        XCTAssertTrue(m.touchedTools.contains("色溫"))
        let before = m.scale
        m.pick(m.cells[5])   // 右邊：橫軸往正
        XCTAssertGreaterThan(m.vector.warmth, film.vector.warmth)
        XCTAssertLessThan(m.scale, before)
        XCTAssertEqual(m.cells[4].vector, m.vector)
        m.back()
        XCTAssertEqual(m.vector, film.vector)
        m.back()
        XCTAssertEqual(m.stage, .directions)
        XCTAssertFalse(m.canGoBack)
    }

    func testQuickStartRemembersLastExportLook() {
        let d = UserDefaults(suiteName: "quick-\(UUID())")!
        var look = Look(name: "我的")
        look.basic.vibrance = 0.4
        let id = UUID()
        QuickStart.remember(look: look, sourceID: id, defaults: d)
        let lib = LookLibrary(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let (back, source) = QuickStart.last(library: lib, defaults: d)
        XCTAssertEqual(back.basic.vibrance, 0.4)
        XCTAssertEqual(source, id)
        let fresh = QuickStart.last(library: lib, defaults: UserDefaults(suiteName: "quick-\(UUID())")!)
        XCTAssertEqual(fresh.1, lib.builtins.first?.id)
    }
}
