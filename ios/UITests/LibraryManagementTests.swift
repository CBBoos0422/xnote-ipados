import XCTest

final class LibraryManagementTests: XCTestCase {
    @MainActor private func firstLaunch(language: String) -> XCUIApplication {
        let app = XCUIApplication()
        prepareUITestApp(app)
        app.launchEnvironment["XNOTES_SKIP_GUIDE"] = nil
        app.launchEnvironment["XNOTES_RESET_GUIDE"] = "1"
        app.launchArguments += ["-AppleLanguages", "(\(language))"]
        app.launch()
        app.launchEnvironment["XNOTES_RESET_GUIDE"] = nil
        XCTAssertTrue(app.buttons["guide.next"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["library.create"].exists)
        return app
    }

    @MainActor private func captureGuide(_ name: String, in app: XCUIApplication, page: String, title: String) {
        let heading = app.staticTexts["guide.\(page)"]
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(heading.label, title)
        for row in 0..<3 {
            let tip = app.staticTexts["guide.\(page).tip.\(row)"]
            XCTAssertTrue(tip.waitForExistence(timeout: 5))
            XCTAssertFalse(tip.label.isEmpty || tip.label.hasPrefix("guide."), tip.label)
        }
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name; shot.lifetime = .keepAlways; add(shot)
    }

    @MainActor func testFirstNoteGuideAndLibraryReplay() {
        continueAfterFailure = false
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        let app = firstLaunch(language: language)
        let chinese = language == "zh-Hans"
        captureGuide("29-first-note", in: app, page: "start", title: chinese ? "写下第一篇笔记" : "Your first note")
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["guide.back"].waitForExistence(timeout: 5))
        captureGuide("30-writing-guide", in: app, page: "write", title: chinese ? "给书写留出空间" : "Make room to write")
        app.buttons["guide.back"].tap()
        XCTAssertFalse(app.buttons["guide.back"].exists)
        app.buttons["guide.next"].tap()
        app.buttons["guide.next"].tap()
        XCTAssertTrue(app.buttons["guide.finish"].waitForExistence(timeout: 5))
        captureGuide("31-classroom-guide", in: app, page: "class", title: chinese ? "在课上作图和写公式" : "From sketch to graph")
        app.buttons["guide.finish"].tap()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 15))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["library.guide"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["guide.skip"].exists)
        app.buttons["library.guide"].tap()
        XCTAssertTrue(app.buttons["guide.next"].waitForExistence(timeout: 5))
        app.buttons["guide.skip"].tap()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 10))
    }

    @MainActor func testChineseGuideInterruptionAndSkip() {
        continueAfterFailure = false
        let app = firstLaunch(language: "zh-Hans")
        XCTAssertEqual(app.buttons["guide.next"].label, "继续")
        captureGuide("32-guide-zh", in: app, page: "start", title: "写下第一篇笔记")
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["guide.skip"].waitForExistence(timeout: 20))
        app.buttons["guide.skip"].tap()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 10))
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["guide.skip"].exists)
    }

    @MainActor func testRenameFolderTrashRestoreAndRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--document-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch(); XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20)); app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 15))
        let old = app.staticTexts["document.title"].label
        app.buttons["test.storageReplay"].tap(); app.buttons["document.close"].tap()
        let original = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", old)).firstMatch
        XCTAssertTrue(original.waitForExistence(timeout: 20)); let rowID = original.identifier
        original.press(forDuration: 1); app.buttons["files.rename"].tap()
        XCTAssertTrue(app.buttons["files.clearName"].waitForExistence(timeout: 5))
        app.buttons["files.clearName"].tap()
        XCTAssertFalse(app.buttons["files.save"].isEnabled)
        app.buttons["files.cancel"].tap()
        XCTAssertTrue(app.buttons[rowID].waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons[rowID].label, old)
        app.buttons[rowID].press(forDuration: 1); app.buttons["files.rename"].tap()
        let name = "Notebook-" + String(UUID().uuidString.prefix(6))
        let field = app.textFields["files.name"]
        replaceUITestText(field, with: name, in: app)
        app.buttons["files.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", name), evaluatedWith: app.buttons[rowID]); waitForExpectations(timeout: 10)
        app.buttons["files.newFolder"].tap()
        typeUITestName(field, text: name + "-folder"); app.buttons["files.save"].tap()
        let folder = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "files.folder.", name + "-folder")).firstMatch
        reveal(folder, in: app)
        let folderID = String(folder.identifier.dropFirst("files.folder.".count))
        app.buttons[rowID].press(forDuration: 1); app.buttons["files.move"].tap(); app.buttons["files.destination.\(folderID)"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons[rowID]); waitForExpectations(timeout: 10)
        folder.tap(); XCTAssertTrue(app.buttons[rowID].waitForExistence(timeout: 10))
        app.buttons[rowID].press(forDuration: 1); app.buttons["files.toTrash"].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons[rowID]); waitForExpectations(timeout: 10)
        app.buttons["files.location"].tap(); app.buttons["files.scope.trash"].tap()
        XCTAssertTrue(app.buttons[rowID].waitForExistence(timeout: 10)); app.buttons[rowID].tap()
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: app.buttons[rowID]); waitForExpectations(timeout: 10)
        app.terminate(); app.launch()
        XCTAssertTrue(app.buttons["files.location"].waitForExistence(timeout: 20))
        reveal(app.buttons["files.folder.\(folderID)"], in: app); app.buttons["files.folder.\(folderID)"].tap()
        XCTAssertTrue(app.buttons[rowID].waitForExistence(timeout: 10)); XCTAssertEqual(app.buttons[rowID].label, name)
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); shot.name = "16-library-management"; shot.lifetime = .keepAlways; add(shot)
        app.buttons[rowID].tap(); XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 15)); XCTAssertEqual(app.staticTexts["document.title"].label, name)
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        expectation(for: NSPredicate(format: "value == %@", "1"), evaluatedWith: page); waitForExpectations(timeout: 15)
    }
    @MainActor private func reveal(_ folder: XCUIElement, in app: XCUIApplication) {
        let list = app.scrollViews["files.folders"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        for _ in 0..<20 {
            if folder.exists && folder.isHittable { return }
            list.swipeUp()
        }
        XCTFail("Created folder is not reachable")
    }
}
