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
        button.tap()
        XCTAssertTrue(app.staticTexts["原圖"].waitForExistence(timeout: 3))
    }
}
