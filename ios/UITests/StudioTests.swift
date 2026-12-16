import XCTest

final class StudioTests: XCTestCase {
    @MainActor func testStudioNibsAndWritingWindow() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        prepareUITestApp(app)
        app.launchArguments += ["--ink-ui-testing", "--tools-ui-testing", "--brush-ui-testing"]
        app.launch()
        XCTAssertTrue(app.buttons["library.create"].waitForExistence(timeout: 20))
        app.buttons["library.create"].tap()
        let page = app.descendants(matching: .any).matching(identifier: "document.page").firstMatch
        func count(_ n: Int) {
            expectation(for: NSPredicate(format: "value == %@ AND label CONTAINS %@",String(n),"visible:\(n);"),evaluatedWith:page)
            waitForExpectations(timeout:20)
        }
        count(0)
        app.buttons["tool.pen"].tap()
        let title = app.staticTexts["document.title"].label
        for (i,nib) in ["pencil","dashed","speed","taper"].enumerated() {
            app.buttons["brush.settings"].tap()
            let choice = app.buttons["brush.nib." + nib]
            XCTAssertTrue(choice.waitForExistence(timeout: 10))
            choice.tap()
            app.buttons["brush.width.6"].tap()
            page.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).tap()
            app.buttons["test.inkReplay"].tap()
            count(i+1)
        }
        let expected = "pen:1:0:100:6|dashed:0:0:100:6|speed:0:0:100:6|taper:0:0:100:6"
        XCTAssertEqual(app.staticTexts["test.brushEvidence"].label,expected)
        app.buttons["classroom.tools"].tap()
        XCTAssertTrue(app.buttons["lens.start"].waitForExistence(timeout:10))
        app.buttons["lens.start"].tap()
        let lens = app.descendants(matching:.any).matching(identifier:"lens.canvas").firstMatch
        expectation(for:NSPredicate(format:"value == '4'"),evaluatedWith:lens)
        waitForExpectations(timeout:20)
        app.buttons["lens.newline"].tap()
        let shot = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        shot.name = "33-writing-window"; shot.lifetime = .keepAlways; add(shot)
        app.buttons["lens.close"].tap()
        app.buttons["brush.settings"].tap()
        XCTAssertTrue(app.buttons["brush.nib.pressure"].waitForExistence(timeout:5))
        app.buttons["brush.nib.pressure"].tap()
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.8)).tap()
        app.buttons["document.close"].tap()
        let row = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@ AND label == %@", "library.document.", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout:20))
        app.terminate(); app.launch()
        XCTAssertTrue(row.waitForExistence(timeout:20))
        row.tap()
        count(4)
        XCTAssertEqual(app.staticTexts["test.brushEvidence"].label,expected)
        app.buttons["classroom.tools"].tap()
        app.buttons["audio.open"].tap()
        XCTAssertTrue(app.buttons["audio.record"].waitForExistence(timeout:10))
        let audio = XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        audio.name = "34-lesson-audio"; audio.lifetime = .keepAlways; add(audio)
        // 不代替用户点击开始录音，也不在 CI 请求麦克风权限。
    }
}
