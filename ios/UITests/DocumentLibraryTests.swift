import XCTest

/// 注入仅用于保存流程；不代表真实手写输入或画布渲染通过。
final class DocumentLibraryTests: XCTestCase {
    @MainActor
    func testCreateAutosaveCloseAndReopenAfterTermination() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "-AppleLanguages", "(\(language))"]
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 15))
        let title = app.staticTexts["document.title"].label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        expectation(for: NSPredicate(format: "value == %@", "0"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        capture("01-document-created")
        app.buttons["test.storageReplay"].tap()
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        let status = app.staticTexts["document.saveStatus"]
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        capture("02-document-saved")
        app.buttons["document.close"].tap()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 15))
        app.terminate()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(status.label, language == "zh-Hans" ? "已保存" : "Saved")
        capture("03-document-reopened")
        app.buttons["document.addPage"].tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "2/2")
        app.buttons["document.undo"].tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/1")
        app.buttons["document.redo"].tap()
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2")
        app.buttons["document.nextPage"].tap()
        expectation(for: NSPredicate(format: "value == %@", "0"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        app.buttons["document.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        app.buttons["document.close"].tap()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 15))
        app.terminate(); app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        XCTAssertEqual(app.staticTexts["document.pageNumber"].label, "1/2")
        capture("05-page-history-reopened")
    }

    @MainActor
    func testBackgroundRequestsSaveWithDebounceDisabled() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "--disable-debounce-testing", "-AppleLanguages", "(\(language))"]
        XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 15))
        let title = app.staticTexts["document.title"].label
        app.buttons["test.storageReplay"].tap()
        XCTAssertEqual(app.staticTexts["document.saveStatus"].label, language == "zh-Hans" ? "有未保存的修改" : "Unsaved changes")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        let status = app.staticTexts["document.saveStatus"]
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: status)
        waitForExpectations(timeout: 15)
        app.terminate()
        app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page)
        waitForExpectations(timeout: 10)
        capture("04-background-save-reopened")
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
