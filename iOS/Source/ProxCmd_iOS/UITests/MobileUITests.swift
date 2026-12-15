import XCTest

@MainActor final class MobileUITests: XCTestCase {
    func testFullSidebarCanBeHiddenAndRestoredFromHeader() {
        let app = XCUIApplication()
        app.launchArguments = ["--mobile-ui-testing", "--mobile-test-id", UUID().uuidString]
        app.launch()
        let toggle = app.buttons["navigation.drawer"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        XCTAssertTrue(toggle.isHittable)
        let menuInitiallyVisible = app.buttons["navigation.Home"].exists
        let homeBefore = app.staticTexts["HOME"].firstMatch.frame.minX
        let initialToggleLabel = toggle.label
        toggle.tap()
        let menu = app.buttons["navigation.Home"]
        let expectedAfterToggle = !menuInitiallyVisible
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == %@", NSNumber(value: expectedAfterToggle)), object: menu)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed)
        XCTAssertNotEqual(toggle.label, initialToggleLabel)
        let homeAfter = app.staticTexts["HOME"].firstMatch.frame.minX
        if menuInitiallyVisible { XCTAssertLessThan(homeAfter, homeBefore - 100) }
        else { XCTAssertEqual(homeAfter, homeBefore, accuracy: 1) }
        XCTAssertTrue(toggle.isHittable)
        toggle.tap()
        XCTAssertEqual(app.buttons["navigation.Home"].exists, menuInitiallyVisible)
        XCTAssertEqual(app.staticTexts["HOME"].firstMatch.frame.minX, homeBefore, accuracy: 1)
    }
    func testSampleDashboardIsClearlyLabeledAndPopulated() {
        let app = XCUIApplication()
        app.launchArguments = ["--mobile-ui-testing", "--mobile-test-id", UUID().uuidString, "--mobile-fixtures"]
        app.launch()
        XCTAssertTrue(app.staticTexts["home.sampleData"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sample Data · No hardware connected"].exists)
        XCTAssertTrue(app.staticTexts["Unavailable in sample mode"].exists)
        XCTAssertTrue(app.staticTexts["Training iCLASS Card"].exists || app.staticTexts["Scans"].exists)
        snapshot("Sample-Dashboard")
    }
    func testScanActionButtonsAndLatestRawReadOutput() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mobile-ui-testing", "--mobile-test-id", UUID().uuidString, "--mobile-fixtures"]
        app.launch()
        select("Scan", app: app)
        app.buttons["HF Scan"].tap()
        let read = app.buttons["Read Card"]
        XCTAssertTrue(read.waitForExistence(timeout: 5))
        snapshot("Scan-Result-Raw-Output-Collapsed")
        for name in ["Read Card", "Save to Library", "Raw Output"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.isHittable)
            XCTAssertGreaterThanOrEqual(button.frame.height + 0.01, 44)
            XCTAssertGreaterThanOrEqual(button.frame.minX, 0)
            XCTAssertLessThanOrEqual(button.frame.maxX, app.frame.maxX)
        }
        XCTAssertFalse(app.buttons["Read Blocks"].exists)
        XCTAssertFalse(app.buttons["Dump"].exists)
        app.buttons["Raw Output"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Valid iCLASS tag / PicoPass tag found")).firstMatch.waitForExistence(timeout: 3))
        snapshot("Scan-Result-Raw-Output-Expanded")
        XCTAssertTrue(app.buttons["Copy"].isEnabled)
        app.buttons["Close"].tap()
        read.tap()
        XCTAssertTrue(app.staticTexts["Read complete"].waitForExistence(timeout: 5))
        app.buttons["Raw Output"].tap()
        XCTAssertTrue(app.staticTexts["Mock read · no hardware"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Valid iCLASS tag / PicoPass tag found")).firstMatch.exists)
        app.segmentedControls.buttons["Scan"].tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Valid iCLASS tag / PicoPass tag found")).firstMatch.exists)
        app.buttons["Close"].tap()
        snapshot("Scan-Read-Action-Buttons")
        app.buttons["LF Scan"].tap()
        XCTAssertTrue(app.staticTexts["EM410X"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Dump"].exists)
        XCTAssertFalse(app.buttons["Read Blocks"].exists)
    }
    private func launch(unlocked: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mobile-ui-testing", "--mobile-test-id", UUID().uuidString]
        if unlocked { app.launchArguments.append("--visual-unlocked") }
        app.launch()
        return app
    }
    private func drawer(_ app: XCUIApplication) {
        if app.buttons["navigation.drawer"].exists { app.buttons["navigation.drawer"].tap() }
    }
    private func select(_ route: String, app: XCUIApplication) {
        if route == "Terminal" && app.buttons["safety.header"].label == "Read-Only On" {
            app.buttons["safety.header"].tap()
        }
        drawer(app)
        let button = app.buttons["navigation." + route]
        for _ in 0..<4 where !button.isHittable { app.scrollViews["navigation.items"].swipeUp() }
        XCTAssertTrue(button.waitForExistence(timeout: 3))
        button.tap()
        if app.buttons["navigation.close"].exists { app.buttons["navigation.drawer"].tap() }
    }
    private func showTerminalInSecondPane(_ app: XCUIApplication) {
        if app.buttons["safety.header"].label == "Read-Only On" { app.buttons["safety.header"].tap() }
        app.buttons["workspace.View 2"].tap()
        app.buttons["workspace.option.Terminal"].tap()
    }
    func testTerminalNavigationLockAndExistingSessionSurviveReadOnlyChange() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mobile-ui-testing", "--mobile-test-id", UUID().uuidString, "--mobile-fixtures"]
        app.launch()
        drawer(app)
        XCTAssertFalse(app.buttons["navigation.Terminal"].isEnabled)
        snapshot("Read-Only-Locked-Terminal-Navigation")
        app.buttons["navigation.drawer"].tap()
        app.buttons["workspace.mode"].tap()
        app.buttons["Split-View"].tap()
        let selector = app.buttons["workspace.View 2"]
        XCTAssertTrue(selector.waitForExistence(timeout: 3))
        selector.tap()
        let locked = app.buttons["workspace.option.Terminal"]
        XCTAssertTrue(locked.exists)
        XCTAssertFalse(locked.isEnabled)
        snapshot("Read-Only-Locked-Workspace-Selector")
        app.terminate()
        app.launch()
        app.buttons["safety.header"].tap()
        app.buttons["workspace.mode"].tap()
        app.buttons["Split-View"].tap()
        app.buttons["workspace.View 2"].tap()
        app.buttons["workspace.option.Terminal"].tap()
        XCTAssertTrue(app.textFields["Type a command"].waitForExistence(timeout: 3))
        app.buttons["safety.header"].tap()
        XCTAssertFalse(app.textFields["Type a command"].exists)
        XCTAssertTrue(app.staticTexts["CONNECTION"].exists)
        XCTAssertTrue(app.staticTexts["Mock reader · no hardware"].exists)
    }
    private func snapshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways
        add(attachment)
    }
    func testTerminalOutputKeepsHeightDuringSyntheticStreamingAndRepeatRun() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--mobile-ui-testing", "--mobile-test-id", UUID().uuidString,
                               "--mobile-fixtures", "--mobile-terminal-stream-fixture"]
        app.launch()
        select("Terminal", app: app)
        let output = app.scrollViews["terminal.output"]
        XCTAssertTrue(output.waitForExistence(timeout: 5))
        let field = app.textFields["Type a command"]
        field.tap()
        field.typeText("hw version")
        let idleHeight = output.frame.height
        field.typeText("\n")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@",
            "Sample output line 5")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(output.frame.height + 2, idleHeight)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@",
            "Sample output line 24")).firstMatch.waitForExistence(timeout: 5))
        let completedHeight = output.frame.height
        XCTAssertGreaterThanOrEqual(completedHeight + 2, idleHeight)
        snapshot("Terminal-Streaming-Keyboard")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10) + "help\n")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@",
            "Sample output line 24 for help")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(output.frame.height, completedHeight, accuracy: 2)
        snapshot("Terminal-Repeated-Command")
    }
    func testWiFiConnectionFormUsesDefaultPortAndGuidedEntry() {
        let app = launch()
        let wifi = app.segmentedControls.buttons["Wi-Fi"]
        XCTAssertTrue(wifi.waitForExistence(timeout: 3))
        wifi.tap()
        XCTAssertTrue(app.textFields["Hostname or IP address"].exists)
        XCTAssertFalse(app.textFields["Port"].exists)
        XCTAssertTrue(app.buttons["Connect"].exists)
        snapshot("Wi-Fi-Connection-UI")
    }
    func testIPhoneHomeDrawerProfileAndSynchronizedSafety() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["CONNECTION"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["CLIENT"].exists)
        XCTAssertTrue(app.staticTexts["READER"].exists)
        snapshot("iPhone-Home-Dark")
        drawer(app)
        XCTAssertTrue(app.buttons["navigation.profile"].exists)
        XCTAssertFalse(app.buttons["navigation.Achievements"].exists)
        XCTAssertFalse(app.buttons["navigation.Write"].isEnabled)
        XCTAssertFalse(app.buttons["navigation.Security Tools"].isEnabled)
        snapshot("iPhone-Drawer-Dark-Emulate-Icon")
        if app.buttons["navigation.drawer"].exists { app.buttons["navigation.drawer"].tap() }
        app.buttons["safety.header"].tap()
        XCTAssertEqual(app.buttons["safety.header"].label, "Read-Only Off")
        drawer(app)
        XCTAssertTrue(app.buttons["navigation.Write"].isEnabled)
        XCTAssertTrue(app.buttons["navigation.Security Tools"].isEnabled)
        app.switches["safety.sidebar"].switches.element(boundBy: 0).tap()
        XCTAssertFalse(app.buttons["navigation.Write"].isEnabled)
        app.buttons["navigation.profile"].tap()
        XCTAssertTrue(app.staticTexts["Profile"].waitForExistence(timeout: 3))
        snapshot("iPhone-Profile")
    }
    func testDeviceDetailsTerminalAndLibrary() {
        let app = launch()
        select("Device", app: app)
        XCTAssertTrue(app.staticTexts["HARDWARE"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Firmware"].exists)
        XCTAssertFalse(app.staticTexts["Use Mac Firmware Manager"].exists)
        snapshot("iPhone-Device-Details")
        select("Terminal", app: app)
        XCTAssertTrue(app.textFields["Type a command"].exists)
        XCTAssertTrue(app.buttons["Run"].exists)
        XCTAssertTrue(app.staticTexts["ProxCmd_ >"].exists)
        XCTAssertFalse(app.staticTexts["Command reference"].exists)
        snapshot("iPhone-Terminal")
        select("Library", app: app)
        XCTAssertTrue(app.textFields["Search Library"].exists)
        XCTAssertFalse(app.switches["Favorites only"].exists)
    }
    func testSharedAchievementsAndLightMode() {
        let app = launch(unlocked: true)
        select("Achievements", app: app)
        XCTAssertTrue(app.staticTexts["Hello, ProxCmd_"].waitForExistence(timeout: 3))
        snapshot("iPhone-Achievements-Dark")
        select("Settings", app: app)
        app.switches["appearance.dark"].switches.element(boundBy: 0).tap()
        snapshot("iPhone-Settings-Light")
        select("Home", app: app)
        snapshot("iPhone-Home-Light")
    }
    func testPersistenceAndReadOnlyResetsOnRelaunch() {
        let app = launch()
        app.buttons["safety.header"].tap()
        select("Settings", app: app)
        app.switches["appearance.dark"].switches.element(boundBy: 0).tap()
        app.terminate()
        app.launch()
        XCTAssertEqual(app.buttons["safety.header"].label, "Read-Only On")
        select("Settings", app: app)
        XCTAssertEqual(app.switches["appearance.dark"].value as? String, "0")
    }
    func testTerminalHeaderSearchAndInsertWithoutExecution() {
        let app = launch()
        select("Terminal", app: app)
        XCTAssertFalse(app.buttons["Ctrl-C"].exists)
        let title = app.staticTexts["terminal.identity"]
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        XCTAssertTrue(title.label.contains("(Dev Build)"))
        XCTAssertLessThan(title.frame.height, 23)
        let commands = app.buttons["terminal.commands"]
        let history = app.buttons["terminal.history"]
        XCTAssertTrue(commands.exists)
        XCTAssertTrue(history.exists)
        XCTAssertLessThan(abs(commands.frame.midY - app.staticTexts["TERMINAL"].frame.midY), 5)
        snapshot("Terminal-Compact-Header")
        commands.tap()
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "command.result.")).count, 0)
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap(); search.typeText("hw version")
        let result = app.buttons["command.result.hw version"]
        XCTAssertTrue(result.waitForExistence(timeout: 3))
        result.tap()
        XCTAssertFalse(app.searchFields.firstMatch.exists)
        XCTAssertEqual(app.textFields["Type a command"].value as? String, "hw version")
        XCTAssertFalse(app.buttons["terminal.history"].isEnabled)
        app.buttons["Save Prompt"].tap()
        XCTAssertTrue(app.buttons["saved.command.hw version"].waitForExistence(timeout: 3))
        snapshot("Terminal-Selected-Command")
    }

    func testVersionDiscoveryAndSettingsInformation() {
        let app = launch()
        select("Settings", app: app)
        XCTAssertTrue(app.switches["settings.startFromLastTab"].exists)
        XCTAssertFalse(app.switches["Restore last destination"].exists)
        XCTAssertTrue(app.staticTexts["Otherwise, start on Home. Locked tabs fall back to Home."].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "settings.help.")).firstMatch.exists)
        let version = app.buttons["about.version"]
        for _ in 0..<4 where !version.isHittable { app.swipeUp() }
        XCTAssertTrue(version.isHittable)
        for _ in 0..<6 { version.tap() }
        drawer(app)
        XCTAssertFalse(app.buttons["navigation.Achievements"].exists)
        app.buttons["navigation.Settings"].tap()
        app.buttons["navigation.drawer"].tap()
        for _ in 0..<4 where !version.isHittable { app.swipeUp() }
        version.tap()
        select("Achievements", app: app)
        XCTAssertTrue(app.staticTexts["ACHIEVEMENTS"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.buttons["safety.header"].label, "Read-Only On")
        snapshot("Achievements-Normal-Discovery")
    }

    func testUnlockAllRemainsResponsiveAndShowsApprovedAlternate() {
        let app = launch()
        drawer(app); app.buttons["navigation.profile"].tap()
        let field = app.textFields["profile.username"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap(); field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: (field.value as? String)?.count ?? 0) + "UNLOCKALL")
        let start = Date()
        app.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Default"].waitForExistence(timeout: 3))
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        XCTAssertEqual(field.value as? String, "Username")
        app.buttons["Done"].tap()
        select("Achievements", app: app)
        XCTAssertTrue(app.staticTexts["Hello, ProxCmd_"].waitForExistence(timeout: 3))
        for _ in 0..<16 where !app.staticTexts["Phantom Orbit · Signal"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["Phantom Orbit · Signal"].isHittable)
        snapshot("Phantom-Orbit-Shared-Mac-Art")
    }

    func testIPadSharedTwoWorkspaces() throws {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        guard app.windows.firstMatch.frame.width > 700 else { throw XCTSkip("iPad adaptation follows iPhone validation") }
        switchWorkspace(app)
        showTerminalInSecondPane(app)
        XCTAssertTrue(app.buttons["Run"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["CONNECTION"].exists)
        app.buttons["workspace.View 1"].tap(); app.buttons["Device"].tap()
        snapshot("iPad-Mini-Device-Terminal-Split")
        snapshot("iPad-Mini-Terminal-Bottom-Controls")
        snapshot("Compact-Workspace-Selector-Rows")
        let divider = app.otherElements["workspace.divider"]
        waitForAxis(stacked: true, divider: divider)
        XCTAssertEqual(divider.value as? String, "50 percent View 1")
        app.buttons["workspace.View 1"].tap(); app.buttons["Library"].tap()
        XCTAssertTrue(app.textFields["Search Library"].exists)
        moveDivider(divider, dx: 0, dy: 100)
        XCTAssertNotEqual(divider.value as? String, "50 percent View 1")
        moveDivider(divider, dx: 0, dy: -100)
        XCTAssertEqual(divider.value as? String, "50 percent View 1")
        snapshot("iPad-Auto-Top-Bottom")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindow(landscape: true, app: app)
        waitForAxis(stacked: false, divider: divider)
        XCTAssertTrue(app.textFields["Search Library"].exists)
        XCTAssertTrue(app.buttons["Run"].exists)
        snapshot("iPad-Auto-Side-by-Side")
        XCTAssertEqual(app.buttons["safety.header"].label, "Read-Only Off")
    }

    func testFixedHeadersCleanSettingsAndAbout() {
        let app = launch()
        select("Settings", app: app)
        let heading = app.staticTexts["page.heading"]
        let initialY = heading.frame.minY
        XCTAssertFalse(app.staticTexts["Connection"].exists)
        XCTAssertFalse(app.switches["safety.sidebar"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "settings.help.")).firstMatch.exists)
        let version = app.buttons["about.version"]
        for _ in 0..<4 where !version.isHittable { app.swipeUp() }
        XCTAssertEqual(heading.frame.minY, initialY, accuracy: 1)
        XCTAssertEqual(version.label, "Version 1.0")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "@PhantomPlanet")).firstMatch.exists)
        snapshot("Settings-Fixed-Header-About")
    }

    private func switchWorkspace(_ app: XCUIApplication) {
        let target = app.buttons["workspace.mode"].value as? String ?? "Split-View"
        app.buttons["workspace.mode"].tap()
        XCTAssertTrue(app.buttons[target].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons[target == "Split-View" ? "Standard-View" : "Split-View"].exists)
        app.buttons[target].tap()
    }
    func testDuoSettingsRemainOptionalAndManualSplitWorks() {
        let app = launch()
        select("Settings", app: app)
        let automatic = app.switches["settings.duoAutoSplit"]
        XCTAssertTrue(automatic.waitForExistence(timeout: 3))
        XCTAssertEqual(automatic.value as? String, "0")
        XCTAssertFalse(app.buttons["settings.duoSecondView"].exists)
        XCTAssertFalse(app.buttons["settings.duoDefaultView"].exists)
        for _ in 0..<5 where !automatic.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(automatic.isHittable)
        snapshot("Duo-Automatic-Settings-Off")
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["settings.duoSecondView"].waitForExistence(timeout: 3))
        XCTAssertEqual(automatic.value as? String, "1")
        let secondView = app.buttons["settings.duoSecondView"]
        XCTAssertTrue(secondView.exists)
        secondView.tap()
        app.buttons["Currently Open View"].tap()
        XCTAssertTrue(app.buttons["settings.duoDefaultView"].exists)
        automatic.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertFalse(app.buttons["settings.duoSecondView"].exists)
        select("Home", app: app)
        switchWorkspace(app)
        XCTAssertTrue(app.buttons["workspace.View 1"].exists)
        XCTAssertTrue(app.buttons["workspace.View 2"].exists)
    }
    private func moveDivider(_ divider: XCUIElement, dx: CGFloat, dy: CGFloat) {
        let start = divider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: dx, dy: dy)))
    }
    private func waitForWindow(landscape: Bool, app: XCUIApplication) {
        var previous = CGRect.zero
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame.integral
            let stable = frame == previous && (frame.width > frame.height) == landscape
            previous = frame
            return stable
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }
    private func waitForAxis(stacked: Bool, divider: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            divider.exists && (divider.frame.width > divider.frame.height) == stacked
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 5), .completed)
    }
    private func setSplitOrientation(_ title: String, app: XCUIApplication) {
        app.buttons["settings.splitOrientation"].tap()
        app.buttons[title].tap()
    }
    private func verifyTerminalControls(_ app: XCUIApplication, minimumX: CGFloat = 0) {
        let right = app.windows.firstMatch.frame.maxX
        for identifier in ["terminal.history", "terminal.commands"] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.exists)
            XCTAssertGreaterThanOrEqual(button.frame.minX, minimumX)
            XCTAssertLessThanOrEqual(button.frame.maxX, right)
            XCTAssertGreaterThanOrEqual(button.frame.height + 0.01, 44)
        }
        XCTAssertEqual(app.buttons["terminal.history"].label, "History")
        XCTAssertEqual(app.buttons["terminal.commands"].label, "Commands")
        for element in [app.textFields["Type a command"], app.buttons["Run"], app.buttons["Save Prompt"], app.switches["terminal.autoCopy"], app.staticTexts["ProxCmd_ >"], app.buttons["terminal.savedCommands"], app.staticTexts["Auto-copy"]] {
            XCTAssertTrue(element.exists)
            XCTAssertGreaterThanOrEqual(element.frame.minX, minimumX)
            XCTAssertLessThanOrEqual(element.frame.maxX, right)
        }
        XCTAssertGreaterThanOrEqual(app.buttons["Run"].frame.height + 0.01, 44)
        XCTAssertGreaterThanOrEqual(app.buttons["Save Prompt"].frame.height + 0.01, 44)
        XCTAssertTrue(app.staticTexts["terminal.identity.divider"].exists || app.otherElements["terminal.identity.divider"].exists)
    }
    func testSplitDividerAndIndependentSelectors() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        XCTAssertEqual(app.buttons["workspace.mode"].value as? String, "Split-View")
        switchWorkspace(app)
        showTerminalInSecondPane(app)
        XCTAssertEqual(app.buttons["workspace.mode"].value as? String, "Standard-View")
        let divider = app.otherElements["workspace.divider"]
        waitForAxis(stacked: true, divider: divider)
        XCTAssertEqual(divider.value as? String, "50 percent View 1")
        XCTAssertTrue(app.buttons["workspace.View 1"].exists)
        XCTAssertTrue(app.buttons["workspace.View 2"].exists)
        moveDivider(divider, dx: 0, dy: 45)
        XCTAssertNotEqual(divider.value as? String, "50 percent View 1")
        let ratio = divider.value as? String
        app.buttons["workspace.View 1"].tap(); app.buttons["Library"].tap()
        XCTAssertTrue(app.textFields["Search Library"].exists)
        XCTAssertTrue(app.buttons["Run"].exists)
        snapshot("iPhone-Auto-Top-Bottom")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindow(landscape: true, app: app)
        waitForAxis(stacked: false, divider: divider)
        XCTAssertEqual(divider.value as? String, ratio)
        XCTAssertTrue(app.textFields["Search Library"].exists)
        XCTAssertTrue(app.buttons["Run"].exists)
        moveDivider(divider, dx: 300, dy: 0)
        verifyTerminalControls(app, minimumX: divider.frame.maxX)
        snapshot("iPhone-Auto-Side-by-Side-Minimum-Terminal")
        switchWorkspace(app)
        XCTAssertFalse(divider.exists)
        XCTAssertEqual(app.buttons["workspace.mode"].value as? String, "Split-View")
    }

    func testSplitOrientationOverridesPersistAndReturnToAuto() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        select("Settings", app: app)
        setSplitOrientation("Vertical — Side by Side", app: app)
        select("Home", app: app)
        switchWorkspace(app)
        showTerminalInSecondPane(app)
        let divider = app.otherElements["workspace.divider"]
        waitForAxis(stacked: false, divider: divider)
        snapshot("iPhone-Portrait-Forced-Side-by-Side")
        switchWorkspace(app)
        select("Settings", app: app)
        setSplitOrientation("Horizontal — Top & Bottom", app: app)
        app.terminate(); app.launch()
        select("Settings", app: app)
        XCTAssertTrue(app.buttons["settings.splitOrientation"].label.contains("Horizontal — Top & Bottom"))
        select("Home", app: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindow(landscape: true, app: app)
        switchWorkspace(app)
        waitForAxis(stacked: true, divider: divider)
        snapshot("iPhone-Landscape-Forced-Top-Bottom")
        switchWorkspace(app)
        select("Settings", app: app)
        setSplitOrientation("Auto", app: app)
        select("Home", app: app)
        switchWorkspace(app)
        waitForAxis(stacked: false, divider: divider)
        XCUIDevice.shared.orientation = .portrait
        waitForWindow(landscape: false, app: app)
        waitForAxis(stacked: true, divider: divider)
    }

    func testOrientationPreferenceChangesActiveWorkspaceWithoutLosingPanes() {
        XCUIDevice.shared.orientation = .portrait
        let app = launch()
        switchWorkspace(app)
        showTerminalInSecondPane(app)
        let divider = app.otherElements["workspace.divider"]
        waitForAxis(stacked: true, divider: divider)
        app.buttons["workspace.View 1"].tap(); app.buttons["Settings"].tap()
        let control = app.buttons["settings.splitOrientation"]
        let firstPane = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.4))
        for _ in 0..<4 where !control.isHittable {
            firstPane.press(forDuration: 0.01, thenDragTo: firstPane.withOffset(CGVector(dx: 0, dy: -100)))
        }
        XCTAssertTrue(control.isHittable)
        setSplitOrientation("Vertical — Side by Side", app: app)
        waitForAxis(stacked: false, divider: divider)
        XCTAssertTrue(app.buttons["workspace.View 1"].label.contains("Settings"))
        XCTAssertTrue(app.buttons["workspace.View 2"].label.contains("Terminal"))
        XCTAssertTrue(app.buttons["Run"].exists)
        for _ in 0..<4 where !control.isHittable {
            firstPane.press(forDuration: 0.01, thenDragTo: firstPane.withOffset(CGVector(dx: 0, dy: -100)))
        }
        setSplitOrientation("Auto", app: app)
        waitForAxis(stacked: true, divider: divider)
        XCTAssertTrue(app.buttons["workspace.View 1"].label.contains("Settings"))
        XCTAssertTrue(app.buttons["workspace.View 2"].label.contains("Terminal"))
        XCTAssertEqual(divider.value as? String, "50 percent View 1")
        XCTAssertTrue(app.buttons["Run"].exists)
        snapshot("Active-Split-Orientation-Preference")
    }

    func testTerminalResponsiveStandardAndForcedNarrowSplit() {
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        let app = launch()
        select("Terminal", app: app)
        verifyTerminalControls(app)
        snapshot("Terminal-Standard-Portrait-Full-Labels")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForWindow(landscape: true, app: app)
        verifyTerminalControls(app)
        snapshot("Terminal-Standard-Landscape-Full-Labels")
        XCUIDevice.shared.orientation = .portrait
        waitForWindow(landscape: false, app: app)
        select("Settings", app: app)
        setSplitOrientation("Vertical — Side by Side", app: app)
        select("Home", app: app)
        switchWorkspace(app)
        showTerminalInSecondPane(app)
        let divider = app.otherElements["workspace.divider"]
        waitForAxis(stacked: false, divider: divider)
        moveDivider(divider, dx: app.windows.firstMatch.frame.width / 2 - 40, dy: 0)
        verifyTerminalControls(app, minimumX: divider.frame.maxX)
        let scroll = app.scrollViews["terminal.compactScroll"]
        for _ in 0..<4 where !app.switches["terminal.autoCopy"].isHittable { scroll.swipeUp() }
        XCTAssertTrue(app.switches["terminal.autoCopy"].isHittable)
        snapshot("Terminal-Portrait-Minimum-Pane-Full-Labels")
        XCTAssertLessThanOrEqual(app.staticTexts["Saved Commands"].frame.height, 40)
        if scroll.exists { scroll.swipeDown() }
        app.buttons["terminal.commands"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 3))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Run"].exists)
    }

    func testMenuModesEdgeRevealAndVisibility() {
        let app = launch()
        select("Settings", app: app)
        app.buttons["settings.menuMode"].tap()
        app.buttons["Hidden"].tap()
        select("Home", app: app)
        XCTAssertFalse(app.buttons["navigation.profile"].exists)
        let edge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.015, dy: 0.45))
        edge.press(forDuration: 0.1, thenDragTo: edge.withOffset(CGVector(dx: 200, dy: 0)))
        XCTAssertTrue(app.buttons["navigation.profile"].waitForExistence(timeout: 3))
        app.buttons["navigation.Settings"].tap()
        app.buttons["settings.menuMode"].tap(); app.buttons["Slim"].tap()
        XCTAssertTrue(app.buttons["navigation.Terminal"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["navigation.drawer"].exists)
        XCTAssertTrue(app.buttons["navigation.Terminal"].exists)
        app.buttons["safety.header"].tap()
        app.buttons["navigation.Terminal"].tap()
        XCTAssertTrue(app.buttons["terminal.commands"].exists)
        snapshot("Slim-Menu-Terminal")
    }

    func testHistoryRecallAndClearConfirmationPreserveSavedCommands() {
        let app = launch()
        select("Terminal", app: app)
        let input = app.textFields["Type a command"]
        input.tap(); input.typeText("help")
        app.buttons["Save Prompt"].tap()
        XCTAssertTrue(app.buttons["saved.command.help"].waitForExistence(timeout: 3))
        app.buttons["Run"].tap()
        XCTAssertTrue(app.buttons["terminal.history"].waitForExistence(timeout: 3))
        app.buttons["terminal.history"].tap()
        let recalled = app.buttons["help"]
        XCTAssertTrue(recalled.waitForExistence(timeout: 3))
        recalled.tap()
        XCTAssertEqual(input.value as? String, "help")
        select("Settings", app: app)
        let clear = app.buttons["settings.clearHistory"]
        for _ in 0..<4 where !clear.isHittable { app.swipeUp() }
        clear.tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(clear.isEnabled)
        clear.tap(); app.buttons["Clear History"].tap()
        XCTAssertFalse(clear.isEnabled)
        select("Terminal", app: app)
        XCTAssertFalse(app.buttons["terminal.history"].isEnabled)
        XCTAssertTrue(app.buttons["saved.command.help"].exists)
        snapshot("Terminal-History-Cleared-Saved-Command-Preserved")
    }


    func testMenuCustomizationHidesAndRestoresWithoutLosingSafety() {
        let app = launch()
        select("Settings", app: app)
        app.buttons["Menu Order & Visibility"].tap()
        let showTerminal = app.switches["Show Terminal"]
        for _ in 0..<4 where !showTerminal.isHittable { app.swipeUp() }
        showTerminal.switches.element(boundBy: 0).tap()
        let backEdge = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.45))
        backEdge.press(forDuration: 0.01, thenDragTo: backEdge.withOffset(CGVector(dx: app.windows.firstMatch.frame.width * 0.85, dy: 0)))
        snapshot("Menu-After-Back-Swipe")
        XCTAssertTrue(app.buttons["Menu Order & Visibility"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["navigation.close"].exists)
        drawer(app)
        XCTAssertFalse(app.buttons["navigation.Terminal"].exists)
        XCTAssertTrue(app.buttons["navigation.Home"].exists)
        XCTAssertTrue(app.buttons["navigation.Settings"].exists)
        XCTAssertEqual(app.buttons["safety.header"].label, "Read-Only On")
        app.buttons["navigation.drawer"].tap()
        app.buttons["Menu Order & Visibility"].tap()
        let reset = app.buttons["Reset Sidebar"]
        for _ in 0..<5 where !reset.isHittable { app.swipeUp() }
        reset.tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        drawer(app)
        XCTAssertTrue(app.buttons["navigation.Terminal"].exists)
        snapshot("Menu-Customization-Restored")
    }

}
