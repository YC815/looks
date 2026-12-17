import XCTest

/// 第二輪獨立複測（out/dogfood/independent-ios-2.md）的回歸：測試名帶報告項目編號。
@MainActor
final class FixRound2UITests: XCTestCase {
    var app: XCUIApplication!
    private let photos = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("samples/photos").path
    private let shotDir = "/private/tmp/claude-501/s/050922075253/scratchpad/ios-fix2"
    private let batch = ["IMG_0221.HEIC", "IMG_0579.HEIC", "IMG_0594.HEIC", "IMG_0046.HEIC"]

    override func setUp() { continueAfterFailure = false }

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
        try? shot.pngRepresentation.write(to: URL(fileURLWithPath: "\(shotDir)/\(name).png"))
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @discardableResult
    private func wait(_ id: String, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let e = el(id)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "找不到 \(id)", file: file, line: line)
        return e
    }

    private var screenHeight: CGFloat { app.windows.firstMatch.frame.height }

    private func cells() -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'wall.IMG'")).allElementsBoundByIndex
    }

    // MARK: 1

    /// 縮圖牆：格子把牆的可用高度吃滿（至少 85%），不留一大塊空白。
    func testWallCellsFillAvailableHeight() throws {
        launch(try fixture(batch), extra: ["-step", "look", "-wall", "1"])
        let wall = wait("wall")
        wait("wall.IMG_0221")
        Thread.sleep(forTimeInterval: 1.5)
        let frames = cells().map(\.frame).filter { $0.height > 0 }
        snap("1-wall-fill")
        XCTAssertEqual(frames.count, batch.count, "frames=\(frames) wall=\(wall.frame)")
        let top = frames.map(\.minY).min() ?? 0, bottom = frames.map(\.maxY).max() ?? 0
        XCTAssertGreaterThan((bottom - top) / wall.frame.height, 0.85,
                             "格子只佔牆高度的 \(Int((bottom - top) / wall.frame.height * 100))%")
        XCTAssertLessThanOrEqual(bottom, wall.frame.maxY + 1)
    }

    // MARK: 2 3 4

    /// 選 Look 的層直接長在抽屜裡（沒有 sheet）：照片不被壓暗、選完第一下點別處就有效、層從最左邊開始。
    func testLookPickerIsInlineAndStartsAtLeft() throws {
        launch(try fixture(batch), extra: ["-step", "look", "-lookIndex", "10"])
        for round in 0..<3 {
            wait("look.current").tap()
            XCTAssertEqual(app.sheets.count, 0, "選 Look 的層不該是 sheet（會壓暗照片、關閉動畫期間吃掉點擊）")
            let first = wait("look.無")
            XCTAssertTrue(first.isHittable, "列表沒從最左邊開始")
            XCTAssertGreaterThanOrEqual(first.frame.minX, 0)
            if round == 0 { Thread.sleep(forTimeInterval: 2); snap("3-4-look-picker") }
            XCTAssertTrue(wait("photo.canvas").isHittable)
            wait("look.\(["清透", "林蔭", "藍調"][round])").tap()
            el("top.wall").tap()
            XCTAssertTrue(el("wall").waitForExistence(timeout: 1.5), "第 \(round) 輪：選完 Look 後第一下點縮圖牆沒反應")
            el("top.wall").tap()
            XCTAssertTrue(el("wall").waitForNonExistence(timeout: 2))
        }
    }

    // MARK: 5

    /// 命名卡：鍵盤出現前後位置不動、背後畫面不縮；欄位與按鈕是 app 的圓角樣式。
    func testNamingCardDoesNotMoveWithKeyboard() throws {
        launch(nil, extra: ["-sheet", "save"])
        let field = app.textFields["saveLook.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let background = wait("home.pick").frame
        let before = field.frame
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "鍵盤沒出現")
        Thread.sleep(forTimeInterval: 1)
        snap("5-naming-card")
        XCTAssertEqual(field.frame.minY, before.minY, accuracy: 1, "命名卡隨鍵盤跳位")
        XCTAssertEqual(el("home.pick").frame, background, "背後畫面被鍵盤擠變形")
        XCTAssertLessThan(field.frame.maxY, app.keyboards.firstMatch.frame.minY, "欄位被鍵盤蓋住")
        el("saveLook.cancel").tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 3))
    }

    /// 新增 Look 的存檔列（從單張相近進去前先看選單）：名稱欄、儲存鈕不是系統樣式。截圖供人看。
    func testNewLookSheetLooksLikeTheApp() throws {
        launch(nil, extra: ["-sheet", "new"])
        wait("new.similar")
        snap("5-newlook-menu")
        el("new.hald").tap()
        wait("hald.save")
        snap("5-newlook-hald")
    }

    // MARK: 6

    /// 「未完成已滿」的提示框有看得到的取消鈕；取消後框消失。
    func testFullUnfinishedAlertHasCancel() throws {
        launch(nil, extra: ["-sheet", "pending"])
        let cancel = app.alerts.buttons["取消"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "提示框沒有取消鈕")
        XCTAssertTrue(app.alerts.buttons["捨棄最舊的"].exists)
        snap("6-full-alert")
        cancel.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 3))
    }

    // MARK: 9

    /// 混色點照片選色帶：範圍外變灰（截圖看）。
    func testMixerTapShowsAffectedArea() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "mixer"])
        let canvas = wait("photo.canvas")
        Thread.sleep(forTimeInterval: 1)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
        Thread.sleep(forTimeInterval: 1.0)
        snap("9-mixer-tap")
    }

    /// 曲線起手形狀：四顆有各自的辨識名稱（外觀由截圖看）。
    func testCurvePresetsAreDistinct() throws {
        launch(try fixture(["IMG_0046.HEIC"]), extra: ["-step", "look", "-lookIndex", "1", "-tool", "curves"])
        for name in ["直線", "S 型", "反 S", "黑色抬高"] { wait("curve.preset.\(name)") }
        snap("9-curve-presets")
    }
}
