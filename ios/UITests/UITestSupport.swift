import XCTest

/// 每个流程明确设定方向，避免上一流程失败后遗留横屏状态。
@MainActor
func prepareUITestApp(_ app: XCUIApplication) {
    XCUIDevice.shared.orientation = ProcessInfo.processInfo.environment["TEST_ORIENTATION"] == "landscape" ? .landscapeLeft : .portrait
    app.launchEnvironment["MTL_DEBUG_LAYER"] = "1"
}
