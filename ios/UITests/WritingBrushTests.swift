import XCTest

final class WritingBrushTests: XCTestCase {
    @MainActor func testLassoMathLeavesOriginalInkAndAppendsOneUndoableResult() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing","--tools-ui-testing","--math-ink-ui-testing","-AppleLanguages","(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout:20))
        app.buttons["library.create"].tap()
        let page = app.descendants(matching:.any).matching(identifier:"document.page").firstMatch
        func count(_ total: String, _ formulas: Int) {
            expectation(for:NSPredicate(format:"value == %@ AND label CONTAINS %@",total,"math:\(formulas);"),evaluatedWith:page)
            waitForExpectations(timeout:20)
        }
        count("0",0)
        let replay = app.buttons["test.inkReplay"]
        replay.tap(); count("4",0)
        app.buttons["tool.lasso"].tap(); replay.tap()
        expectation(for:NSPredicate(format:"label == '4'"),evaluatedWith:app.staticTexts["test.selectionEvidence"])
        waitForExpectations(timeout:15)
        app.buttons["selection.actions"].tap()
        app.buttons["math.recognize"].tap()
        XCTAssertTrue(app.staticTexts["math.result"].waitForExistence(timeout:15))
        XCTAssertEqual(app.staticTexts["math.result"].label,"≈ 2")
        XCTAssertEqual(app.textViews["math.source"].value as? String,"1+1")
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = "27-math-reading"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["math.append"].tap()
        XCTAssertEqual(app.textViews["math.source"].value as? String,"1+1 ≈ 2")
        let confirm = app.buttons["math.apply"]
        expectation(for:NSPredicate(format:"enabled == true"),evaluatedWith:confirm)
        waitForExpectations(timeout:10)
        confirm.tap(); count("5",1)
        app.buttons["document.undo"].tap(); count("4",0)
        app.buttons["document.redo"].tap(); count("5",1)
    }

    @MainActor func testMatrixInsertUndoSaveAndRestart() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        app.launchArguments += ["--ink-ui-testing"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        let page = app.descendants(matching:.any).matching(identifier:"document.page").firstMatch
        func count(_ n: String) {
            expectation(for:NSPredicate(format:"value == %@",n),evaluatedWith:page)
            waitForExpectations(timeout:20)
        }
        count("0")
        let title = app.staticTexts["document.title"].label
        app.buttons["classroom.tools"].tap()
        XCTAssertTrue(app.buttons["math.open"].waitForExistence(timeout:10))
        app.buttons["math.open"].tap()
        XCTAssertTrue(app.buttons["math.key.7"].waitForExistence(timeout:10))
        app.buttons["math.key.7"].tap()
        let confirm = app.buttons["math.apply"]
        expectation(for:NSPredicate(format:"enabled == true"),evaluatedWith:confirm)
        waitForExpectations(timeout:10)
        let preview = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        preview.name = "26-classroom-formula"; preview.lifetime = .keepAlways; add(preview)
        confirm.tap(); count("1")
        app.buttons["document.undo"].tap(); count("0")
        app.buttons["document.redo"].tap(); count("1")
        app.buttons["document.close"].tap()
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:20))
        app.terminate(); app.launch()
        XCTAssertTrue(row.waitForExistence(timeout:20)); row.tap(); count("1")
        XCTAssertTrue(page.label.contains("math:1;"))
    }

    @MainActor func testBrushStylesOpacityFineWidthAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing", "--tools-ui-testing", "--brush-ui-testing", "-AppleLanguages", "(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20)); app.buttons["library.create"].tap()
        XCTAssertTrue(app.staticTexts["document.title"].waitForExistence(timeout: 20))
        let title = app.staticTexts["document.title"].label
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ value: String) {
            expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@", value, "visible:\(value);"), evaluatedWith: page); waitForExpectations(timeout: 20)
        }
        func evidence(_ value: String) {
            expectation(for: NSPredicate(format: "label == %@", value), evaluatedWith: app.staticTexts["test.brushEvidence"]); waitForExpectations(timeout: 15)
        }
        func dismiss() { page.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).tap() }
        count("0")
        app.buttons["tool.pen"].tap(); app.buttons["brush.settings"].tap()
        XCTAssertTrue(app.buttons["brush.nib.uniform"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["brush.nib.uniform"].label, language == "zh-Hans" ? "等宽笔" : "Monoline")
        app.buttons["brush.nib.uniform"].tap(); app.buttons["brush.width.6"].tap()
        app.buttons["brush.thicker"].tap()
        XCTAssertEqual(app.staticTexts["brush.currentWidth"].label, "7")
        app.buttons["brush.thinner"].tap(); app.buttons["brush.thicker"].tap()
        dismiss(); app.buttons["test.inkReplay"].tap(); count("1")
        let uniform = "pen:0:0:100:7"
        evidence(uniform)
        app.buttons["brush.settings"].tap(); app.buttons["brush.nib.calligraphy"].tap()
        expectation(for: NSPredicate(format: "selected == true AND enabled == true"), evaluatedWith: app.buttons["brush.nib.calligraphy"])
        waitForExpectations(timeout: 5)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "19-writing-brushes"; screenshot.lifetime = .keepAlways; add(screenshot)
        dismiss()
        app.buttons["test.inkCancel"].tap(); count("1"); evidence(uniform)
        app.buttons["test.inkReplay"].tap(); count("2")
        let penPair = uniform + "|calligraphy:1:60:100:7"
        evidence(penPair)
        app.buttons["tool.lasso"].tap(); app.buttons["test.inkReplay"].tap()
        expectation(for: NSPredicate(format: "label == %@", "2"), evaluatedWith: app.staticTexts["test.selectionEvidence"])
        waitForExpectations(timeout: 15)
        app.buttons["selection.actions"].tap(); app.buttons["selection.enlarge"].tap(); count("2")
        evidence("pen:0:0:100:8|calligraphy:1:60:100:8")
        app.buttons["document.undo"].tap(); count("2"); evidence(penPair)
        app.buttons["tool.highlighter"].tap(); app.buttons["brush.settings"].tap()
        app.buttons["brush.width.24"].tap(); app.buttons["brush.opacity.25"].tap()
        dismiss(); app.buttons["test.inkReplay"].tap(); count("3")
        let all = penPair + "|highlighter:0:0:25:24"
        evidence(all)
        app.buttons["document.undo"].tap(); count("2"); evidence(penPair)
        app.buttons["document.redo"].tap(); count("3"); evidence(all)
        // Settings affect only subsequent strokes; they must not restyle saved content.
        app.buttons["brush.settings"].tap(); app.buttons["brush.opacity.75"].tap(); dismiss(); evidence(all)
        app.buttons["document.save"].tap()
        expectation(for: NSPredicate(format: "label == %@", language == "zh-Hans" ? "已保存" : "Saved"), evaluatedWith: app.staticTexts["document.saveStatus"])
        waitForExpectations(timeout: 15)
        app.terminate(); app.launch()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20)); row.tap(); count("3"); evidence(all)
        // Reopened settings persist independently of the strokes already on the page.
        app.buttons["tool.highlighter"].tap(); app.buttons["test.inkReplay"].tap(); count("4")
        evidence(all + "|highlighter:0:0:75:24")
        app.buttons["tool.pen"].tap(); app.buttons["test.inkReplay"].tap(); count("5")
        evidence(all + "|highlighter:0:0:75:24|calligraphy:1:60:100:7")
        // Leave deterministic defaults for other UI flows in the same simulator.
        app.buttons["brush.settings"].tap(); app.buttons["brush.nib.pressure"].tap(); app.buttons["brush.width.6"].tap(); dismiss()
        app.buttons["tool.highlighter"].tap(); app.buttons["brush.settings"].tap(); app.buttons["brush.opacity.90"].tap(); dismiss()
    }
}
