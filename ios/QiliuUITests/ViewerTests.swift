import XCTest

final class ViewerTests: XCTestCase {
  @MainActor func testPanel() {
    let app = XCUIApplication()
    app.launchArguments = ["-traceDrawer", "-uiTest"]
    app.launch()
    let gear = app.buttons["gear"]
    XCTAssertTrue(gear.waitForExistence(timeout: 12))
    let device = XCUIDevice.shared
    let previous = device.orientation
    defer { device.orientation = previous }

    // Portrait on iPhone: channel browser is docked directly below, no drawer button needed.
    device.orientation = .portrait
    XCTAssertTrue(app.textFields["address"].waitForExistence(timeout: 3))
    let portraitTabs = app.segmentedControls.firstMatch
    portraitTabs.buttons["电视"].tap()
    let channel = app.buttons["CCTV-1 综合"]
    XCTAssertTrue(channel.waitForExistence(timeout: 4))
    app.buttons["收藏频道"].firstMatch.tap()
    portraitTabs.buttons["收藏"].tap()
    XCTAssertTrue(channel.exists)
    app.buttons["取消收藏"].firstMatch.tap()
    XCTAssertFalse(channel.exists)
    gear.tap()
    XCTAssertTrue(app.buttons["login"].waitForExistence(timeout: 4))
    app.buttons["关闭设置"].tap()
    XCTAssertTrue(app.buttons["login"].waitForNonExistence(timeout: 3))

    // Landscape: right-side drawer toggled by top-right list button.
    device.orientation = .landscapeLeft
    let list = app.buttons["list"]
    XCTAssertTrue(list.waitForExistence(timeout: 4))
    list.tap()
    XCTAssertTrue(app.textFields["address"].waitForExistence(timeout: 3))
    let landscapeTabs = app.segmentedControls.firstMatch
    landscapeTabs.buttons["电视"].tap()
    XCTAssertTrue(channel.waitForExistence(timeout: 4))
    app.buttons["收藏频道"].firstMatch.tap()
    landscapeTabs.buttons["收藏"].tap()
    XCTAssertTrue(channel.exists)
    app.buttons["取消收藏"].firstMatch.tap()
    XCTAssertFalse(channel.exists)
    list.tap()
    XCTAssertTrue(app.textFields["address"].waitForNonExistence(timeout: 3))
    gear.tap()
    XCTAssertTrue(app.buttons["login"].waitForExistence(timeout: 4))
    app.buttons["关闭设置"].tap()
    XCTAssertTrue(app.buttons["login"].waitForNonExistence(timeout: 3))
  }
}
