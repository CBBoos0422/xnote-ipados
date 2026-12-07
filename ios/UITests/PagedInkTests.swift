import XCTest

/// 确定性输入回放经过正式处理器；这些断言不替代真实 Pencil、防误触或延迟验收。
final class PagedInkTests: XCTestCase {
    @MainActor
    func testPencilContactDefersActionAndBlocksFingerViewportChanges() throws {
        continueAfterFailure = false
        let app = XCUIApplication(); prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing", "--pencil-ui-testing", "-AppleLanguages", "(\(language))"]
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ value: String) {
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: page)
            waitForExpectations(timeout: 15)
        }
        count("0")
        app.buttons["test.pencilDown"].tap()
        let before = page.label
        // 模拟接触保持期间仍注入真实模拟器手指手势；不宣称真实掌触已验收。
        let from = page.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.45))
        from.press(forDuration: 0.05, thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.55)))
        page.pinch(withScale: 1.5, velocity: 1)
        XCTAssertEqual(page.label, before)
        app.buttons["test.pencilTap"].tap()
        XCTAssertEqual(app.staticTexts["test.pencilTool"].label, "pen")
        app.buttons["test.pencilUp"].tap()
        count("1")
        XCTAssertEqual(app.staticTexts["test.pencilTool"].label, "eraser")
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "1:4:0:0")
        app.buttons["test.pencilTap"].tap()
        XCTAssertEqual(app.staticTexts["test.pencilTool"].label, "pen")
        app.buttons["test.pencilDown"].tap(); app.buttons["test.pencilTap"].tap()
        app.buttons["test.pencilCancel"].tap()
        XCTAssertEqual(app.staticTexts["test.pencilTool"].label, "pen")
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "1:4:0:0")
        page.pinch(withScale: 1.5, velocity: 1)
        expectation(for: NSPredicate(format: "NOT label CONTAINS %@", "zoom:100;"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        app.buttons["document.undo"].tap(); count("0")
        app.buttons["document.redo"].tap(); count("1")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "17-pencil-contact"; attachment.lifetime = .keepAlways; add(attachment)
    }

    @MainActor
    func testRapidStrokesWhilePreviousFrameIsBuilding() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing", "--rapid-ink-ui-testing", "-AppleLanguages", "(\(language))"]
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        expectation(for: NSPredicate(format: "value == %@", "0"), evaluatedWith: page)
        waitForExpectations(timeout: 15)
        // 同一主线程回调内连续提交两笔，后台帧没有机会在两笔之间发布。
        app.buttons["test.inkReplay"].tap()
        expectation(for: NSPredicate(format: "value == %@", "2"), evaluatedWith: page)
        waitForExpectations(timeout: 15)
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "2:8:0:2")
        app.buttons["document.undo"].tap()
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page)
        waitForExpectations(timeout: 15)
        app.buttons["document.redo"].tap()
        expectation(for: NSPredicate(format: "value == %@", "2"), evaluatedWith: page)
        waitForExpectations(timeout: 15)
    }

    @MainActor
    func testInkEraseUndoSaveAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing", "-AppleLanguages", "(\(language))"]
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 15))
        let title = app.staticTexts["document.title"].label
        XCTAssertEqual(app.buttons["tool.pen"].label, language == "zh-Hans" ? "笔" : "Pen")
        XCTAssertEqual(app.buttons["tool.highlighter"].label, language == "zh-Hans" ? "荧光笔" : "Highlighter")
        XCTAssertEqual(app.buttons["tool.eraser"].label, language == "zh-Hans" ? "整笔橡皮" : "Stroke eraser")
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ value: String) {
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: page)
            waitForExpectations(timeout: 15)
        }
        count("0")
        app.buttons["test.inkCancel"].tap()
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "0:0:0:0")
        app.buttons["test.inkReplay"].tap()
        count("1")
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "1:4:0:1")
        app.buttons["document.undo"].tap()
        count("0") // 迟到修正不新增撤销步骤。
        app.buttons["document.redo"].tap()
        count("1")
        app.buttons["tool.highlighter"].tap()
        app.buttons["test.inkReplay"].tap()
        count("2")
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "2:8:0:2")
        app.buttons["tool.eraser"].tap()
        app.buttons["test.inkCancel"].tap()
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "2:8:0:2")
        app.buttons["test.inkReplay"].tap()
        count("0")
        app.buttons["document.undo"].tap()
        count("2") // 一次撤销恢复整个擦除手势命中的两笔。
        page.pinch(withScale: 1.5, velocity: 1)
        expectation(for: NSPredicate(format: "NOT label CONTAINS %@", "zoom:100;"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(page.label.hasPrefix("Page;zoom:"))
        let beforePan = page.label
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05,
            thenDragTo: page.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.55)))
        expectation(for: NSPredicate(format: "label != %@", beforePan), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        app.buttons["document.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: app.staticTexts["document.saveStatus"])
        waitForExpectations(timeout: 15)
        app.terminate(); app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        count("2")
        XCTAssertEqual(app.staticTexts["test.inkEvidence"].label, "2:8:0:2")
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "06-paged-ink-reopened"; attachment.lifetime = .keepAlways; add(attachment)
    }
}
