import XCTest

final class PageManagementTests: XCTestCase {
    @MainActor func testReorderDeleteUndoAndReopenPages() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch(); XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20)); app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 15)); let title = app.staticTexts["document.title"].label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ value: String) { expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: page); waitForExpectations(timeout: 15) }
        app.buttons["test.storageReplay"].tap(); count("1")
        app.buttons["document.addPage"].tap(); count("0")
        app.buttons["document.pages"].tap(); app.buttons["pages.actions"].tap(); app.buttons["pages.moveEarlier"].tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2"); count("0")
        app.buttons["document.nextPage"].tap(); count("1")
        app.buttons["pages.actions"].tap(); app.buttons["pages.delete"].tap()
        // iOS 26 的确认弹出层会把同一按钮暴露为父子两个 AX 节点。
        app.sheets.buttons.matching(identifier: "pages.deleteConfirm").firstMatch.tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/1"); count("0")
        app.buttons["document.undo"].tap(); app.buttons["document.nextPage"].tap(); count("1")
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "15-page-management"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["document.close"].tap(); XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 15))
        app.terminate(); app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20)); row.tap(); count("0")
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2")
        app.buttons["document.nextPage"].tap(); count("1")
    }
}
