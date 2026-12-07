import XCTest

final class DrawingToolsTests: XCTestCase {
    @MainActor func testBrushLassoMoveCancelDeleteUndoAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing", "--tools-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20)); app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 20))
        let title = app.staticTexts["document.title"].label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ value: String) {
            expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: page); waitForExpectations(timeout: 20)
        }
        func evidence(_ value: String) {
            expectation(for: NSPredicate(format: "label == %@", value), evaluatedWith: app.staticTexts["test.styleEvidence"]); waitForExpectations(timeout: 15)
        }
        count("0")
        app.buttons["brush.settings"].tap()
        XCTAssertTrue(app.buttons["brush.width.12"].waitForExistence(timeout: 5))
        app.buttons["brush.width.12"].tap(); app.buttons["brush.color.red"].tap()
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).tap()
        app.buttons["test.inkReplay"].tap(); count("1"); evidence("12:198,40,40,255:320")
        app.buttons["tool.lasso"].tap(); app.buttons["test.inkReplay"].tap()
        expectation(for: NSPredicate(format: "label == %@", "1"), evaluatedWith: app.staticTexts["test.selectionEvidence"])
        waitForExpectations(timeout: 15)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "13-brush-lasso"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.buttons["test.inkCancel"].tap(); evidence("12:198,40,40,255:320")
        app.buttons["test.inkReplay"].tap(); count("1"); evidence("12:198,40,40,255:420")
        app.buttons["document.undo"].tap(); count("1"); evidence("12:198,40,40,255:320")
        app.buttons["test.inkReplay"].tap()
        expectation(for: NSPredicate(format: "label == %@", "1"), evaluatedWith: app.staticTexts["test.selectionEvidence"])
        waitForExpectations(timeout: 15)
        app.buttons["selection.actions"].tap(); app.buttons["selection.enlarge"].tap(); count("1")
        expectation(for: NSPredicate(format: "label BEGINSWITH %@", "15:198,40,40,255:"), evaluatedWith: app.staticTexts["test.styleEvidence"]); waitForExpectations(timeout: 15)
        app.buttons["document.undo"].tap(); count("1"); evidence("12:198,40,40,255:320")
        app.buttons["test.inkReplay"].tap()
        expectation(for: NSPredicate(format: "label == %@", "1"), evaluatedWith: app.staticTexts["test.selectionEvidence"]); waitForExpectations(timeout: 15)
        app.buttons["selection.actions"].tap(); app.buttons["selection.delete"].tap(); count("0")
        app.buttons["document.undo"].tap(); count("1")
        app.buttons["document.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: app.staticTexts["document.saveStatus"])
        waitForExpectations(timeout: 15)
        app.terminate(); app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20)); row.tap(); count("1"); evidence("12:198,40,40,255:320")
    }
}
