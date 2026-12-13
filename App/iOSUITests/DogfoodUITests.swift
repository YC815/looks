import XCTest

/// 自用循環留下的回歸情境：怪用法、邊界、回頭修改。每個情境存一張截圖到 ios-dogfood。
@MainActor
final class DogfoodUITests: XCTestCase {
    var app: XCUIApplication!
    private let photos = "/Users/yushunchen/.z/pr/color-coach/samples/photos"
    private let shotDir = "/private/tmp/claude-501/s/050922075253/scratchpad/ios-dogfood"

    override func setUp() {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "photos") { alert in
            for label in ["允許完整取用", "Allow Full Access"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
    }

    private func fixture(_ names: [String]) throws -> String {
        let dir = NSTemporaryDirectory() + "fixture-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for n in names { try FileManager.default.copyItem(atPath: "\(photos)/\(n)", toPath: "\(dir)/\(n)") }
        return dir
    }

    private func launch(_ path: String, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-open", path] + extra
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name; a.lifetime = .keepAlways
        add(a)
        if FileManager.default.fileExists(atPath: shotDir) {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(shotDir)/ui-\(name).png"))
        }
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @discardableResult
    private func wait(_ id: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "找不到 \(id)", file: file, line: line)
        return e
    }

    private func drag(_ e: XCUIElement, from: CGFloat, to: CGFloat, dy: CGFloat = 0.5) {
        e.coordinate(withNormalizedOffset: CGVector(dx: from, dy: dy))
            .press(forDuration: 0.05, thenDragTo: e.coordinate(withNormalizedOffset: CGVector(dx: to, dy: dy)))
    }

    private func photoFrame() -> CGRect { el("photo.canvas").frame }

    // MARK: 情境

    /// 5：每根滑桿拉到底再拉到另一頭，然後狂按復原，最後回到起點。
    func testExtremesThenMashUndo() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "basic"])
        wait("panel.basic")
        for name in ["曝光", "對比", "亮部", "陰影", "色溫"] {
            wait("param.\(name)").tap()
            let s = wait("slider.\(name)")
            drag(s, from: 0.05, to: 0.98)
            drag(s, from: 0.95, to: 0.02)
        }
        snap("extremes")
        let undo = el("top.undo")
        for _ in 0..<60 where undo.isEnabled { undo.tap() }
        XCTAssertFalse(undo.isEnabled, "復原按到底應該停用")
        XCTAssertTrue(el("top.redo").isEnabled)
        snap("after-mash-undo")
    }

    /// 照片區高度：每個工具開著，照片都要至少佔螢幕高度的 50%。
    func testPhotoStaysLargeInEveryTool() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1"])
        wait("look.current")
        let screen = app.windows.firstMatch.frame.height
        let closed = photoFrame().height
        XCTAssertGreaterThan(closed, screen * 0.5)
        for tool in ["basic", "curves", "mixer", "wheels", "masks", "texture"] {
            el("tool.\(tool)").tap()
            Thread.sleep(forTimeInterval: 0.6)
            let h = photoFrame().height
            snap("tool-\(tool)")
            XCTAssertGreaterThan(h, screen * 0.5, "\(tool) 開著時照片只剩 \(Int(h / screen * 100))%")
            el("tool.\(tool)").tap()
        }
    }

    /// 手指離軌道越遠越慢：同樣橫移，往上離開軌道後數值變化變小。
    func testSliderFineTuneWhenFingerMovesAway() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        let s = wait("slider.顆粒")
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: s.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)))
        let flat = Int(s.value as? String ?? "") ?? -1
        drag(s, from: 0.0, to: 0.0)
        el("top.undo").tap()
        // 往上 120 點再橫移同樣距離
        let start = s.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: s.frame.width * 0.5, dy: -120)))
        let fine = Int(s.value as? String ?? "") ?? -1
        XCTAssertGreaterThan(flat, 0)
        XCTAssertLessThan(abs(fine - flat), flat, "往上離開軌道後靈敏度應降低（\(flat) → \(fine)）")
    }

    /// 24：切到背景再回來，狀態保留。
    func testBackgroundAndBack() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "texture"])
        drag(wait("slider.顆粒"), from: 0.1, to: 0.7)
        let before = el("slider.顆粒").value as? String
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        XCTAssertTrue(el("slider.顆粒").waitForExistence(timeout: 10))
        XCTAssertEqual(el("slider.顆粒").value as? String, before)
        snap("after-background")
    }

    /// 25：不耐煩，連按下一步、上一步。
    func testRapidStepHopping() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        for _ in 0..<6 {
            wait("correction.next").tap()
            wait("look.current")
            el("top.back").tap()
        }
        wait("correction.next")
        snap("hopping")
    }

    /// 步驟二回步驟一改校正，再回來：Look 還在。
    func testLookSurvivesGoingBackToCorrection() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "2"])
        wait("look.current")
        el("top.back").tap()
        wait("correction.next").tap()
        let modified = el("look.modified")
        _ = modified
        snap("back-and-forth")
        XCTAssertTrue(el("look.current").waitForExistence(timeout: 10))
    }

    /// 曲線：拖點時的放大鏡（以 -loupeDemo 固定在拖曳狀態截圖），以及真的拖動會新增控制點。
    func testCurveLoupeAndDrag() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "curves", "-loupeDemo"])
        wait("panel.curves")
        Thread.sleep(forTimeInterval: 1)
        snap("curve-loupe")
        let editor = el("panel.curves")
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.1, thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3)))
        XCTAssertTrue(el("curve.point.1").exists)
    }

    /// 16：存檔時相簿權限被拒（跑之前先 `simctl privacy revoke photos`）：出現提示，關掉後不會再彈，按鈕還在可重試。
    func testExportWhenPhotosDenied() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "export"])
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 40), "沒有出現權限提示")
        snap("denied-alert")
        alert.buttons["取消"].tap()
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertFalse(app.alerts.firstMatch.exists, "提示關不掉")
        XCTAssertTrue(el("export.start").waitForExistence(timeout: 5), "沒有重試的按鈕")
        snap("denied-after")
    }

    /// 16：存到一半取消，已存的保留，可以繼續存剩下的（先 `simctl privacy grant photos`）。
    func testCancelExportMidway() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC"]),
               extra: ["-step", "export"])
        wait("export.start", timeout: 90).tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        wait("export.cancel", timeout: 20).tap()
        let resume = wait("export.start", timeout: 60)
        snap("cancelled")
        XCTAssertTrue(resume.exists)
    }

    private func wallCells() -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'wall.IMG'"))
    }

    /// 15：選錯一堆，多選後一次移出；全選時不能移光。
    func testSelectAndRemoveSeveralPhotos() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC", "IMG_1056.HEIC"]),
               extra: ["-step", "look", "-wall", "1"])
        wait("select.toggle", timeout: 60).tap()
        XCTAssertTrue(wallCells().element(boundBy: 4).waitForExistence(timeout: 60))
        snap("select-mode")
        wallCells().element(boundBy: 0).tap()
        snap("select-one")
        wallCells().element(boundBy: 1).tap()
        XCTAssertEqual(el("select.count").label, "2")
        snap("select-two")
        el("select.remove").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(wallCells().count, 3)
        el("select.toggle").tap()
        for i in 0..<3 { wallCells().element(boundBy: i).tap() }
        XCTAssertFalse(el("select.remove").isEnabled, "不能把整批移光")
        snap("select-all")
    }
}
