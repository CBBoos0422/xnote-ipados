import XCTest

final class PDFWorkspaceTests: XCTestCase {
    @MainActor func testPDFImportInkReopenAndPortableOriginal() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--pdf-ui-testing", "--document-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["test.importPDF"].waitForExistence(timeout: 20))
        app.buttons["test.importPDF"].tap()
        let title = app.staticTexts["document.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        let name = title.label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func ready(_ count: String) {
            expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@", count, "pdf:true"), evaluatedWith: page)
            waitForExpectations(timeout: 20)
        }
        ready("0")
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2")
        app.buttons["document.nextPage"].tap(); ready("0")
        app.buttons["test.storageReplay"].tap(); ready("1")
        app.buttons["test.verifyPortable"].tap()
        expectation(for: NSPredicate(format: "label == %@", "valid"), evaluatedWith: app.staticTexts["test.portableEvidence"])
        waitForExpectations(timeout: 20)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "11-pdf-ink-portable"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.terminate(); app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20)); row.tap(); ready("0")
        app.buttons["document.nextPage"].tap(); ready("1")
    }
}
