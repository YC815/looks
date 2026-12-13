import XCTest

/// 獨立測試報告（out/dogfood/independent-ios.md）的回歸：每個測試對應報告編號。
@MainActor
final class IndependentFixUITests: XCTestCase {
    var app: XCUIApplication!
    private let photos = "/Users/yushunchen/.z/pr/color-coach/samples/photos"
    private let shotDir = "/private/tmp/claude-501/s/050922075253/scratchpad/ios-fix"

    override func setUp() {
        continueAfterFailure = false
    }

    private func fixture(_ names: [String]) throws -> String {
        let dir = NSTemporaryDirectory() + "fixture-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for n in names { try FileManager.default.copyItem(atPath: "\(photos)/\(n)", toPath: "\(dir)/\(n)") }
        return dir
    }

    private func launch(_ path: String?, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = (path.map { ["-open", $0] } ?? []) + extra
        app.launch()
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: shot)
        a.name = name; a.lifetime = .keepAlways
        add(a)
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(shotDir)/ui-\(name).png"))
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @discardableResult
    private func wait(_ id: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "找不到 \(id)", file: file, line: line)
        return e
    }

    /// #3：比較按鈕。步驟二點一下＝顯示「沒套 Look」，再點一下＝關。混色工具開著也一樣。
    func testCompareButtonTogglesInLookStep() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "mixer"])
        wait("photo.canvas")
        let button = wait("compare.button")
        let badge = app.staticTexts["沒套 Look"]
        XCTAssertFalse(badge.exists)
        button.tap()
        XCTAssertTrue(badge.waitForExistence(timeout: 3), "點比較鈕後沒出現「沒套 Look」")
        snap("compare-on")
        button.tap()
        XCTAssertTrue(badge.waitForNonExistence(timeout: 3))
    }

    /// #3：步驟一的比較鈕顯示原圖。
    func testCompareButtonInCorrection() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        let button = wait("compare.button")
        XCTAssertTrue(app.staticTexts["校正前"].waitForExistence(timeout: 10), "分隔線沒標哪邊是校正前")
        snap("correction-split")
        button.tap()
        XCTAssertTrue(app.staticTexts["原圖"].waitForExistence(timeout: 3))
    }

    private func drag(_ e: XCUIElement, from: CGFloat, to: CGFloat) {
        e.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: e.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
    }

    /// #6 #7 #17：Look 改過才出現「存成 Look」；命名框一出現鍵盤就在，第一下點「儲存」就存；預設名不是「我的 Look 1」。
    func testSaveLookEntryAndNaming() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "basic"])
        wait("panel.basic")
        XCTAssertFalse(el("savelook.button").exists, "沒改動時不該出現存成 Look")
        wait("param.對比").tap()
        drag(wait("slider.對比"), from: 0.5, to: 0.8)
        el("tool.basic").tap()
        let save = wait("savelook.button")
        snap("savelook-entry")
        save.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3), "命名框出現時鍵盤沒有就緒")
        let name = field.value as? String ?? ""
        XCTAssertFalse(name.hasPrefix("我的 Look"), "預設名稱太籠統：\(name)")
        XCTAssertFalse(name.isEmpty)
        snap("savelook-alert")
        app.alerts.buttons["儲存"].firstMatch.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
        XCTAssertFalse(el("savelook.button").waitForExistence(timeout: 2), "存好後 Look 已是乾淨的，不該還有存成 Look")
        XCTAssertEqual(el("top.step").value as? String, "2 / 3 Look", "只存 Look 不該跳去存檔頁")
    }

    /// #2：再開一批，舊的未完成還在，首頁並排列出。
    func testUnfinishedSessionsAreKept() throws {
        launch(try fixture(["IMG_0046.HEIC"]))
        wait("top.back").tap()
        XCTAssertTrue(wait("home.unfinished.0").exists)
        app.terminate()
        launch(try fixture(["IMG_0221.HEIC"]))
        wait("top.back").tap()
        XCTAssertTrue(wait("home.unfinished.1").exists, "第二批不該蓋掉第一批")
        snap("home-two-unfinished")
    }
}
