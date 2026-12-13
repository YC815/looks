import XCTest
import LooksEngine
@testable import Looks_macOS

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
        s.editLook("a") { $0.basic.exposure = 0.3 }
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

    func testMonochromeLookIgnoresGroupStrength() throws {
        let s = session(photos: 2)
        let ids = s.photos.map(\.id)
        let ink = try XCTUnwrap(s.library.builtins.first { $0.name == "墨影" })
        XCTAssertTrue(ink.look.isMonochrome)
        XCTAssertFalse(try XCTUnwrap(s.library.builtins.first { $0.name == "暮色" }).look.isMonochrome)
        s.replaceState { $0.groups = [PhotoGroup(label: "黃昏", photoIDs: ids, strengthScale: 0.66)] }
        s.applyLook(s.library.builtins[0])
        XCTAssertEqual(s.state.application(for: ids[0]).strength, 0.66, accuracy: 1e-9)
        s.applyLook(ink)
        XCTAssertEqual(s.state.application(for: ids[0]).strength, 1, accuracy: 1e-9)
    }

    func testLookLibraryRoundTrip() throws {
        let dir = tempDir()
        let lib = LookLibrary(directory: dir)
        XCTAssertEqual(lib.builtins.count, 6)
        var look = Look(name: "我的")
        look.basic.exposure = 0.3
        try lib.save(look)
        try lib.rename(look.id, to: "改名")
        let dup = try lib.duplicate(look.id)
        let reloaded = LookLibrary(directory: dir)
        XCTAssertEqual(Set(reloaded.custom.map(\.name)), ["改名", "改名 副本"])
        XCTAssertEqual(reloaded.item(look.id)?.look.basic.exposure ?? 0, 0.3, accuracy: 1e-9)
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
        let store = SessionStore(url: dir.appendingPathComponent("s.json"))
        // 照片檔不存在時 read() 會濾掉；先建出檔案。
        let files = (0..<3).map { dir.appendingPathComponent("p\($0).jpg") }
        for f in files { try Data([0]).write(to: f) }
        let s2 = EditSession(urls: files, library: s.library)
        s2.setKnob(.warmth, 30)
        s2.step = .look
        try store.write(s2.snapshot())
        let snap = try XCTUnwrap(store.read())
        let r = EditSession.restore(snap, library: s.library, store: store)
        XCTAssertEqual(r.step, .look)
        XCTAssertEqual(r.state.application.warmth, 0.3, accuracy: 1e-9)
        XCTAssertEqual(r.photos.map(\.id), s2.photos.map(\.id))
    }
}
