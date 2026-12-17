import XCTest

/// 在模擬器上實際走一遍：校正、Look、工具、存檔。關鍵步驟截圖附在測試結果裡。
@MainActor
final class FlowUITests: XCTestCase {
    var app: XCUIApplication!
    private let photos = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples/photos").path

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

    /// 系統的相簿權限提示：用中斷監看器按「允許完整取用」，再點一下畫面觸發它。
    private func allowPhotosIfAsked(timeout: TimeInterval = 40) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end && !el("export.done").exists {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
    }

    private func fixture(_ names: [String]) throws -> String {
        let dir = NSTemporaryDirectory() + "fixture-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for n in names { try FileManager.default.copyItem(atPath: "\(photos)/\(n)", toPath: "\(dir)/\(n)") }
        return dir
    }

    private func launch(_ folder: String, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-open", folder] + extra
        app.launch()
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func wait(_ id: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(id)
        if !e.waitForExistence(timeout: timeout) { print(app.debugDescription) }
        XCTAssertTrue(e.exists, "找不到 \(id)", file: file, line: line)
        return e
    }

    /// 第 n 個內建 Look 的縮圖（0 是「無」）。不依賴 Look 名稱。
    private func lookTile(_ n: Int) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'look.' AND NOT identifier IN {'look.current','look.modified'}"))
            .element(boundBy: n)
    }

    private func drag(_ e: XCUIElement, from: CGFloat, to: CGFloat, dy: CGFloat = 0.5) {
        e.coordinate(withNormalizedOffset: CGVector(dx: from, dy: dy))
            .press(forDuration: 0.1, thenDragTo: e.coordinate(withNormalizedOffset: CGVector(dx: to, dy: dy)))
    }

    /// 單張：校正 → 套 Look → 拖滑桿 → 拖曲線點 → 存檔 → 完成回首頁。
    func testSinglePhotoFullFlow() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        let next = wait("correction.next")
        shot("1 校正")
        next.tap()

        _ = wait("look.current")
        let look = lookTile(3)
        XCTAssertTrue(look.waitForExistence(timeout: 20))
        look.tap()
        shot("2 套上 Look")

        // 滑桿
        el("tool.basic").tap()
        wait("param.對比").tap()
        let contrast = wait("slider.對比")
        drag(contrast, from: 0.5, to: 0.8)
        XCTAssertNotEqual(contrast.value as? String, "0", "滑桿沒動")
        shot("3 基本：對比拖動後")

        // 曲線：在框中間按住往上拖，會新增並移動一個控制點
        el("tool.curves").tap()
        let editor = wait("panel.curves")
        let box = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        box.press(forDuration: 0.1, thenDragTo: editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        XCTAssertTrue(el("curve.point.1").waitForExistence(timeout: 5), "曲線沒有新增控制點")
        shot("4 曲線拖點後")

        el("tool.curves").tap()
        el("top.save").tap()
        let once = app.buttons["只用在這次"]
        XCTAssertTrue(once.waitForExistence(timeout: 5))
        shot("5 存檔選項")
        once.tap()
        allowPhotosIfAsked()

        _ = wait("export.done", timeout: 90)
        shot("6 存檔完成")
        el("export.done").tap()
        XCTAssertTrue(el("home.pick").waitForExistence(timeout: 10))
    }

    /// 批次：校正總覽 → Look → 縮圖牆 → 這張 → 清除。
    func testBatchFlow() throws {
        launch(try fixture(["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0739.HEIC"]))
        let next = wait("correction.next")
        _ = wait("correction.section.fine", timeout: 60)
        shot("B1 批次校正總覽")
        next.tap()

        wait("look.current").tap()
        let tile = lookTile(2)
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.tap()
        app.swipeDown(velocity: .fast)
        shot("B2 批次 Look")
        el("top.wall").tap()
        _ = wait("wall")
        shot("B3 縮圖牆")
        el("top.wall").tap()

        el("scope.this").tap()
        let strength = wait("slider.強度")
        drag(strength, from: 0.7, to: 0.3)
        XCTAssertTrue(el("scope.clear").waitForExistence(timeout: 5), "「這張」範圍的調整沒有留下差異")
        shot("B4 只改這張")
        el("scope.clear").tap()
        XCTAssertFalse(el("scope.clear").waitForExistence(timeout: 2))
    }

    /// 復原與重做按鈕。
    func testUndoRedo() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "2"])
        let undo = wait("top.undo")
        el("tool.texture").tap()
        drag(wait("slider.顆粒"), from: 0.1, to: 0.6)
        XCTAssertTrue(undo.isEnabled)
        undo.tap()
        XCTAssertTrue(el("top.redo").isEnabled)
    }
}
