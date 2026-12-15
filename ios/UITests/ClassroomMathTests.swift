import XCTest

final class ClassroomMathTests: XCTestCase {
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
        app.buttons["tool.lasso"].tap()
        let recognize = app.buttons["math.recognizeSelection"]
        XCTAssertTrue(recognize.waitForExistence(timeout: 5))
        XCTAssertFalse(recognize.isEnabled)
        let frame = recognize.frame
        XCTAssertGreaterThanOrEqual(frame.width, 56)
        XCTAssertGreaterThanOrEqual(frame.height, 56)
        replay.tap()
        expectation(for:NSPredicate(format:"label == '4'"),evaluatedWith:app.staticTexts["test.selectionEvidence"])
        waitForExpectations(timeout:15)
        XCTAssertTrue(recognize.isEnabled && recognize.isHittable)
        XCTAssertEqual(recognize.frame, frame)
        recognize.tap()
        XCTAssertTrue(app.textViews["math.source"].waitForExistence(timeout: 15))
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
        XCTAssertEqual(app.staticTexts["test.formulaSource"].label,"1+1 ≈ 2")
        app.buttons["document.undo"].tap(); count("4",0)
        XCTAssertEqual(app.staticTexts["test.formulaSource"].label,"none")
        app.buttons["document.redo"].tap(); count("5",1)
        XCTAssertEqual(app.staticTexts["test.formulaSource"].label,"1+1 ≈ 2")
    }

    @MainActor func testPlotPreviewAndReopen() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        let language = ProcessInfo.processInfo.environment["TEST_LANGUAGE"] ?? "en"
        app.launchArguments += ["--ink-ui-testing","--math-ink-ui-testing","-AppleLanguages","(\(language))"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout:20))
        app.buttons["library.create"].tap()
        let page = app.descendants(matching:.any).matching(identifier:"document.page").firstMatch
        func count(_ n: Int) {
            expectation(for:NSPredicate(format:"value == %@ AND label CONTAINS %@",String(n),"math:\(n);"),evaluatedWith:page)
            waitForExpectations(timeout:20)
        }
        count(0)
        let title = app.staticTexts["document.title"].label
        app.buttons["classroom.tools"].tap()
        app.buttons["math.open"].tap()
        let plot = app.buttons["math.plot"]
        XCTAssertTrue(plot.waitForExistence(timeout:10))
        plot.tap()
        let confirm = app.buttons["math.apply"]
        expectation(for:NSPredicate(format:"enabled == true"),evaluatedWith:confirm)
        waitForExpectations(timeout:15)
        let expression = #"\plot{x^2;sin(x)}"#
        XCTAssertEqual(app.textViews["math.source"].value as? String,expression)
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = "28-math-plot"; shot.lifetime = .keepAlways; add(shot)
        confirm.tap(); count(1)
        app.buttons["document.close"].tap()
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:20))
        app.terminate(); app.launch()
        XCTAssertTrue(row.waitForExistence(timeout:20))
        row.tap(); count(1)
        XCTAssertEqual(app.staticTexts["test.formulaSource"].label,expression)
    }
}
