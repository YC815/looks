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
        s.onlyThisPhoto = true
        s.setKnob(.strength, 60)
        XCTAssertEqual(s.state.effectiveApplication(for: id).strength, 0.6, accuracy: 1e-9)
        s.onlyThisPhoto = false
        s.setKnob(.strength, 80)
        let delta = s.state.deltas[id]!.application.strength
        XCTAssertEqual(delta, -0.4, accuracy: 1e-9)
        XCTAssertEqual(s.state.effectiveApplication(for: id).strength, 0.4, accuracy: 1e-9)
        XCTAssertEqual(s.state.effectiveApplication(for: s.photos[0].id).strength, 0.8, accuracy: 1e-9)
    }

    func testOnlyThisPhotoResetsWhenSwitchingPhoto() {
        let s = session()
        s.onlyThisPhoto = true
        s.select(s.photos[2].id)
        XCTAssertFalse(s.onlyThisPhoto)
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
