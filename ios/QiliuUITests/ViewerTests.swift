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
    XCTAssertEqual(app.segmentedControls.count, 0)
    let channel = app.buttons["CCTV-1 综合"]
    XCTAssertTrue(channel.waitForExistence(timeout: 4))
    channel.press(forDuration: 1.2)
    app.buttons["收藏"].tap()
    app.buttons["allFavorites"].tap()
    XCTAssertTrue(app.buttons["取消收藏"].waitForExistence(timeout: 4))
    app.buttons["取消收藏"].firstMatch.tap()
    XCTAssertTrue(channel.waitForNonExistence(timeout: 3))
    app.buttons["favoritesBack"].tap()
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
    app.buttons["allFavorites"].tap()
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
    let all = app.buttons["allTVCountries"]
    XCTAssertTrue(all.waitForExistence(timeout: 12))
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
    american.press(forDuration: 1.2)
    app.buttons["收藏"].tap()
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

  @MainActor func testUnplayableChannelsAreMarkedWithReason() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-pickerFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    let cctv = app.buttons["CCTV-1 综合"].firstMatch
    XCTAssertTrue(cctv.waitForExistence(timeout: 12))
    XCTAssertTrue((cctv.value as? String ?? "").contains("无法播放，官方加密"))
    app.buttons["japanCountryFilter"].tap()
    let tokyo = app.buttons["TV Tokyo"]
    XCTAssertTrue(tokyo.waitForExistence(timeout: 5))
    XCTAssertTrue((tokyo.value as? String ?? "").contains("无法播放，线路已失效"))
    XCTAssertFalse((app.buttons["Weathernews"].value as? String ?? "").contains("无法播放"))
  }

  @MainActor func testBlockedCCTVExplainsWithoutRetry() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-cctvPlaybackFailureFixture", "-tvNavigationFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    XCTAssertTrue(app.staticTexts["此频道无法播放"].waitForExistence(timeout: 12))
    XCTAssertTrue(app.buttons["lineDiagnosis"].exists)
    XCTAssertFalse(app.buttons["立即重试"].exists)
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

  @MainActor func testPortraitPickerExpandsRestoresAndListsFavorites() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-pickerFixture"]
    XCUIDevice.shared.orientation = .portrait
    app.launch()
    func shot(_ name: String) {
      let attachment = XCTAttachment(screenshot: app.screenshot())
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    }

    let grabber = app.buttons["pickerGrabber"]
    XCTAssertTrue(grabber.waitForExistence(timeout: 12))
    // 控制条淡出后点画面唤回。
    Thread.sleep(forTimeInterval: 4)
    shot("idle")
    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.19)).tap()
    XCTAssertTrue(app.buttons["gear"].waitForExistence(timeout: 3))
    Thread.sleep(forTimeInterval: 0.5)
    shot("collapsed")
    XCTAssertEqual(app.buttons["阿梨"].firstMatch.value as? String, "正在看")
    XCTAssertEqual(app.buttons["北川"].value as? String, "直播中")
    XCTAssertEqual(app.buttons["青柠"].value as? String, "未开播")

    let mini = app.buttons["miniPlayer"]
    XCTAssertFalse(mini.exists)
    grabber.tap()
    XCTAssertTrue(mini.waitForExistence(timeout: 3))
    Thread.sleep(forTimeInterval: 0.8)
    shot("expanded")
    mini.tap()
    XCTAssertTrue(mini.waitForNonExistence(timeout: 3))

    // 上拉展开，下拖迷你条恢复。
    grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
    XCTAssertTrue(mini.waitForExistence(timeout: 3))
    mini.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.45)))
    XCTAssertTrue(mini.waitForNonExistence(timeout: 3))

    app.buttons["allFavorites"].tap()
    XCTAssertTrue(app.buttons["favoritesBack"].waitForExistence(timeout: 3))
    Thread.sleep(forTimeInterval: 0.6)
    shot("all-favorites")
    app.buttons["favoritesBack"].tap()

    app.buttons["japanCountryFilter"].tap()
    XCTAssertTrue(app.buttons["TV Tokyo"].waitForExistence(timeout: 5))
    Thread.sleep(forTimeInterval: 2)
    shot("region-JP")
  }

  @MainActor func testDanmakuRecordAndUndoRemovedFavorite() {
    let app = XCUIApplication()
    app.launchArguments = ["-uiTest", "-pickerFixture", "-danmakuFixture"]
    let device = XCUIDevice.shared
    device.orientation = .portrait
    defer { device.orientation = .portrait }
    app.launch()
    func shot(_ name: String) {
      let attachment = XCTAttachment(screenshot: app.screenshot())
      attachment.name = name
      attachment.lifetime = .keepAlways
      add(attachment)
    }
    let button = app.buttons["danmaku"]
    // 淡出的控制条在无障碍树里仍然存在，这里先等它淡出，再点画面唤回。
    func wake(_ x: Double, _ y: Double) {
      Thread.sleep(forTimeInterval: 4)
      app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
    }
    func openRecord() {
      XCTAssertTrue(button.waitForExistence(timeout: 12))
      wake(0.5, 0.19)
      button.tap()
    }
    let close = app.buttons["收起弹幕记录"]

    openRecord()
    XCTAssertTrue(close.waitForExistence(timeout: 3))
    Thread.sleep(forTimeInterval: 1.5)
    shot("danmaku-portrait")
    close.tap()
    XCTAssertTrue(close.waitForNonExistence(timeout: 3))

    device.orientation = .landscapeLeft
    Thread.sleep(forTimeInterval: 1.5)
    XCTAssertTrue(button.waitForExistence(timeout: 5))
    wake(0.3, 0.5)
    button.tap()
    XCTAssertTrue(close.waitForExistence(timeout: 3))
    Thread.sleep(forTimeInterval: 1.5)
    // app.screenshot() 在横屏下会裁掉一部分，这里拍整个屏幕。
    let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    landscape.name = "danmaku-landscape"
    landscape.lifetime = .keepAlways
    add(landscape)
    close.tap()

    device.orientation = .portrait
    let all = app.buttons["allFavorites"]
    XCTAssertTrue(all.waitForExistence(timeout: 5))
    all.tap()
    let remove = app.buttons.matching(identifier: "取消收藏")
    XCTAssertTrue(remove.firstMatch.waitForExistence(timeout: 4))
    let count = remove.count
    // 画面上淡出的收藏按钮同名，只点列表里的那一个。
    let listTop = app.buttons["favoritesBack"].frame.maxY
    let row = remove.allElementsBoundByIndex.first { $0.frame.minY > listTop }
    XCTAssertNotNil(row)
    row?.tap()
    let undo = app.buttons["undoFavorite"]
    XCTAssertTrue(undo.waitForExistence(timeout: 3))
    Thread.sleep(forTimeInterval: 0.5)
    shot("undo-favorite")
    undo.tap()
    XCTAssertTrue(undo.waitForNonExistence(timeout: 3))
    XCTAssertEqual(remove.count, count)
    app.buttons["favoritesBack"].tap()

    // 设置里关掉后控制条不再有按钮。
    let gear = app.buttons["gear"]
    func setEnabled() {
      gear.tap()
      let toggle = app.switches["弹幕记录"]
      XCTAssertTrue(toggle.waitForExistence(timeout: 4))
      shot("danmaku-setting")
      toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
      app.buttons["关闭设置"].tap()
      XCTAssertTrue(toggle.waitForNonExistence(timeout: 3))
    }
    wake(0.5, 0.19)
    setEnabled()
    XCTAssertTrue(button.waitForNonExistence(timeout: 3))
    setEnabled()
    XCTAssertTrue(button.waitForExistence(timeout: 3))
  }
}
