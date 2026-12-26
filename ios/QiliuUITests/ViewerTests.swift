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

  @MainActor func testTVDiagnosticsAndNativeJapanChannels() {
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
    XCTAssertTrue(app.buttons["TV Tokyo"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["TVer 民放五大台"].exists)
    XCTAssertFalse(app.buttons["japanOfficialDisclosure"].exists)
    let authorized = app.buttons["authorizedTV-ann-news24"]
    for _ in 0..<4 where !authorized.isHittable { app.swipeUp() }
    XCTAssertTrue(authorized.waitForExistence(timeout: 5))
    authorized.tap()
    XCTAssertTrue(app.descendants(matching: .any)["authorizedTVFixture"].waitForExistence(timeout: 5))
    app.buttons["完成"].tap()
    let native = XCTAttachment(screenshot: app.screenshot())
    native.name = "日本原生播放频道"
    native.lifetime = .keepAlways
    add(native)
    XCTAssertFalse(app.buttons["CCTV-1 综合"].exists)
    // No external page or media is opened by this test.
  }

  @MainActor func testTVHomeCountriesFavoritesAndCustomSource() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-tvNavigationFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let tv = app.segmentedControls.firstMatch.buttons["电视"]
    XCTAssertTrue(tv.waitForExistence(timeout: 12))
    tv.tap()
    let all = app.buttons["allTVCountries"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["American Fixture"].exists)
    let homeShot = XCTAttachment(screenshot: app.screenshot())
    homeShot.name = "常用电视首页"
    homeShot.lifetime = .keepAlways
    add(homeShot)
    all.tap()
    let us = app.buttons["allTVRegion-US"]
    XCTAssertTrue(us.waitForExistence(timeout: 5))
    if !us.isHittable { app.swipeUp() }
    us.tap()
    let american = app.buttons["American Fixture"]
    XCTAssertTrue(american.waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["French Fixture"].exists)
    app.buttons["收藏频道"].firstMatch.tap()
    app.buttons["tvDirectoryHome"].tap()
    XCTAssertTrue(american.waitForExistence(timeout: 4))

    let manage = app.buttons["manageCustomTV"]
    for _ in 0..<5 where !manage.isHittable { app.swipeUp() }
    XCTAssertTrue(manage.waitForExistence(timeout: 4))
    manage.tap()
    let add = app.buttons["addCustomTV"]
    XCTAssertTrue(add.waitForExistence(timeout: 5))
    add.tap()
    let name = app.textFields["customTVName"]
    XCTAssertTrue(name.waitForExistence(timeout: 4))
    name.tap()
    name.typeText("Local Fixture")
    let address = app.textFields["customTVAddress"]
    address.tap()
    address.typeText("https://example.invalid/live.m3u8")
    app.buttons["saveCustomTV"].tap()
    XCTAssertTrue(app.staticTexts["Local Fixture"].waitForExistence(timeout: 5))
    app.buttons["完成"].tap()
    XCTAssertTrue(app.buttons["allTVCountries"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.buttons["关闭开播提醒"].exists)
  }

  @MainActor func testCCTVOfficialFallbackInsideApp() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-cctvOfficialFixture", "-tvNavigationFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let fallback = app.buttons["switchCCTVOfficial"]
    XCTAssertTrue(fallback.waitForExistence(timeout: 12))
    XCTAssertTrue(fallback.isHittable)
    fallback.tap()
    XCTAssertTrue(app.navigationBars["CCTV-1 综合"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.descendants(matching: .any)["cctvOfficialFixture"].exists)
    XCTAssertTrue(app.buttons["retryNativeCCTV"].exists)
    app.buttons["closeCCTVOfficial"].tap()
    XCTAssertTrue(fallback.waitForExistence(timeout: 5))
    let tv = app.segmentedControls.firstMatch.buttons["电视"]
    XCTAssertTrue(tv.waitForExistence(timeout: 4))
    tv.tap()
    let international = app.buttons["cctvInternationalPlayer"]
    for _ in 0..<5 where !international.isHittable { app.swipeUp() }
    XCTAssertTrue(international.waitForExistence(timeout: 4))
    international.tap()
    XCTAssertTrue(app.navigationBars["CCTV-4 中文国际（亚洲）"].waitForExistence(timeout: 5))
    XCTAssertTrue(app.descendants(matching: .any)["cctvOfficialFixture"].exists)
    XCTAssertFalse(app.buttons["retryNativeCCTV"].exists)
    app.buttons["closeCCTVOfficial"].tap()
  }

  @MainActor func testTVSearchBeforeOpeningDirectory() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-tvNavigationFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let address = app.textFields["address"]
    XCTAssertTrue(address.waitForExistence(timeout: 10))
    address.tap()
    address.typeText("TV Tokyo")
    let native = app.buttons["TV Tokyo"]
    XCTAssertTrue(native.waitForExistence(timeout: 10))
    XCTAssertFalse(app.staticTexts["TVer 民放五大台"].exists)
    let searchShot = XCTAttachment(screenshot: app.screenshot())
    searchShot.name = "电视东京原生搜索"
    searchShot.lifetime = .keepAlways
    add(searchShot)
  }

}
