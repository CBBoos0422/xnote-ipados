import XCTest

final class PDFNavigationRecoveryTests: XCTestCase {
    @MainActor func testPageSidebarJumpAndMissingOriginalRecovery() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--relink-ui-testing", "--document-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20)); app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 20))
        let previousTitle = app.staticTexts["document.title"].label
        app.buttons["test.storageReplay"].tap()
        app.buttons["workspace.sidebarToggle"].tap()
        app.buttons["test.missingPDF"].tap()
        XCTAssertTrue(app.buttons["pdf.relinkCancel"].waitForExistence(timeout: 20))
        app.buttons["pdf.relinkCancel"].tap()
        XCTAssertEqual(app.staticTexts["document.title"].label, previousTitle)
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "library.document.", "Missing PDF ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); row.tap()
        XCTAssertTrue(app.buttons["test.relinkWrong"].waitForExistence(timeout: 15)); app.buttons["test.relinkWrong"].tap()
        XCTAssertTrue(app.staticTexts["pdf.relinkError"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["pdf.relinkError"].label, language == "zh-Hans" ? "所选文件与原件不同，请选择这份笔记最初使用的 PDF。" : "This is a different file. Choose the original PDF used by this note.")
        app.buttons["test.relinkOriginal"].tap()
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@", "0", "pdf:true"), evaluatedWith: page); waitForExpectations(timeout: 25)
        let title = app.staticTexts["document.title"].label
        app.buttons["document.pages"].tap()
        XCTAssertTrue(app.buttons["pages.item.1"].waitForExistence(timeout: 10)); app.buttons["pages.item.1"].tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "2/2")
        let number = app.textFields["pages.number"]
        number.tap(); number.typeText(XCUIKeyboardKey.delete.rawValue + "1")
        XCTAssertEqual(number.value as? String, "1")
        number.typeText("\n")
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2")
        // 提交后仍保留侧栏按钮入口，不借坐标点击绕过键盘遮挡或辅助功能命中。
        app.buttons["pages.go"].tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2")
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "14-pdf-pages-recovered"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.buttons["pages.close"].tap()
        app.terminate(); app.launch()
        let recovered = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(recovered.waitForExistence(timeout: 20)); recovered.tap()
        expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@", "0", "pdf:true"), evaluatedWith: page); waitForExpectations(timeout: 20)
    }
}
