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
  @MainActor func testLiveAlertsAreIndependentOfBookmarks() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-liveAlertFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let gear = app.buttons["gear"]
    XCTAssertTrue(gear.waitForExistence(timeout: 12))
    func bell(_ name: String) -> XCUIElement {
      app.buttons.matching(NSPredicate(format: "identifier == %@ AND value CONTAINS %@", "liveAlertBell", name)).firstMatch
    }
    let alice = bell("测试主播 A")
    let bob = bell("测试主播 B")
    XCTAssertTrue(alice.waitForExistence(timeout: 4))
    XCTAssertTrue(bob.waitForExistence(timeout: 4))
    XCTAssertEqual(alice.label, "开启开播提醒")
    XCTAssertEqual(bob.label, "开启开播提醒")
    alice.tap()
    XCTAssertEqual(alice.label, "关闭开播提醒")
    XCTAssertEqual(bob.label, "开启开播提醒")
    // A stays subscribed when its bookmark is removed.
    app.buttons["取消收藏"].firstMatch.tap()
    XCTAssertFalse(alice.exists)
    XCTAssertTrue(bob.exists)
    gear.tap()
    XCTAssertTrue(app.switches["liveAlertsEnabled"].waitForExistence(timeout: 5))
    if !alice.isHittable { app.swipeUp() }
    XCTAssertTrue(alice.waitForExistence(timeout: 4))
    XCTAssertEqual(alice.label, "关闭开播提醒")
    alice.tap()
    XCTAssertFalse(alice.exists)
    let count = app.descendants(matching: .any)["liveAlertsCount"].firstMatch
    XCTAssertTrue(count.waitForExistence(timeout: 4))
    XCTAssertEqual(count.value as? String, "0 位")
  }

  @MainActor func testTVDiagnosticsAndOfficialJapanEntrance() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-tvDiagnosticsFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let diagnostics = app.buttons["lineDiagnosis"]
    XCTAssertTrue(diagnostics.waitForExistence(timeout: 12))
    XCTAssertTrue(diagnostics.isHittable)
    diagnostics.tap()
    XCTAssertTrue(app.navigationBars["线路诊断"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.staticTexts["HTTP 403"].exists)
    XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "仅凭 403 无法判断")).firstMatch.exists)
    XCTAssertTrue(app.buttons["probeManifests"].exists)
    let sheet = XCTAttachment(screenshot: app.screenshot())
    sheet.name = "诊断详情"
    sheet.lifetime = .keepAlways
    add(sheet)
    app.buttons["完成"].tap()

    let tv = app.segmentedControls.firstMatch.buttons["电视"]
    XCTAssertTrue(tv.waitForExistence(timeout: 4))
    tv.tap()
    let japan = app.buttons["japanCountryFilter"]
    XCTAssertTrue(japan.waitForExistence(timeout: 4))
    japan.tap()
    XCTAssertTrue(app.buttons["japanOfficialDisclosure"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.staticTexts["テレビ東京"].waitForExistence(timeout: 4))
    XCTAssertTrue(app.staticTexts["TVer 民放五大台"].exists)
    let official = XCTAttachment(screenshot: app.screenshot())
    official.name = "日本频道官方入口"
    official.lifetime = .keepAlways
    add(official)
    XCTAssertFalse(app.buttons["CCTV-1 综合"].exists)
    // No external page or media is opened by this test.
  }

}
