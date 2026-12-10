import XCTest

/// Build 24 automated tap-through of MAC_TEST_CHECKLIST.md. Signed-out only, Debug build only.
/// Launches with -ccUITest (no analytics writes) and, for the first launch of a test, -ccUITestReset (clean settings).
/// No account is used and nothing is submitted: reports are opened but never sent, blocks are device-only.
/// Every step attaches a screenshot (kept in the .xcresult; export with `xcresulttool export attachments`).
final class CoastCalendarUITests: XCTestCase {
    var app: XCUIApplication!
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    var shotIndex = 0

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        app = XCUIApplication()
    }

    // MARK: helpers

    func launch(reset: Bool = true) {
        app.launchArguments = ["-ccUITest"] + (reset ? ["-ccUITestReset"] : [])
        app.launch()
    }

    func shot(_ name: String) {
        shotIndex += 1
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = String(format: "%02d-%@", shotIndex, name)
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Any element whose label starts with / contains the text.
    func any(_ text: String, contains: Bool = true) -> XCUIElement {
        let format = contains ? "label CONTAINS %@" : "label BEGINSWITH %@"
        return app.descendants(matching: .any).matching(NSPredicate(format: format, text)).firstMatch
    }

    func button(_ text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", text)).firstMatch
    }

    @discardableResult
    func waitFor(_ element: XCUIElement, _ seconds: TimeInterval = 15, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), "Missing: \(element)", file: file, line: line)
        return element
    }

    func dismissWelcomeIfShown() {
        let getStarted = app.buttons["Get started"]
        if getStarted.waitForExistence(timeout: 12) {
            shot("welcome")
            getStarted.tap()
        }
    }

    /// Taps a system alert button (location / notifications) if one shows.
    func answerSystemAlert(_ labels: [String]) -> Bool {
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 10) else { return false }
        shot("system-alert")
        for label in labels where alert.buttons[label].exists {
            alert.buttons[label].tap()
            return true
        }
        return false
    }

    func tab(_ name: String) {
        let tabButton = app.buttons[name].firstMatch
        waitFor(tabButton).tap()
        sleep(2) // let the tab transition finish before looking at the screen
    }

    func closeAreaSheetIfShown() {
        let done = app.buttons["Done"]
        if done.waitForExistence(timeout: 3) { done.tap() }
    }

    // MARK: 1. Area sheet: single Continue, system prompt, choices after it

    func testAreaSheet_ContinueThenAllow_ShowsChoicesAfterPrompt() {
        app.resetAuthorizationStatus(for: .location)
        launch()
        dismissWelcomeIfShown()
        waitFor(any("Find your area"))
        shot("area-sheet-explainer")
        XCTAssertTrue(button("Continue").exists, "Continue button")
        XCTAssertFalse(button("Not now").exists, "No Not now button")
        XCTAssertFalse(button("Use my location").exists, "No Use my location button")
        XCTAssertFalse(button("Choose an area").exists, "Choices are hidden until after the iOS prompt")
        XCTAssertFalse(button("Register your Organisation").exists)
        button("Continue").tap()
        XCTAssertTrue(answerSystemAlert(["Allow While Using App", "Allow Once"]), "iOS location prompt appeared")
        // After the prompt: choices are offered and Done closes the sheet.
        waitFor(button("Choose an area"), 20)
        shot("area-sheet-after-allow")
        XCTAssertTrue(button("Register your Organisation").exists)
        XCTAssertTrue(button("Create a free account").exists, "signed-out shows Create account")
        XCTAssertFalse(button("Open iPhone Settings").exists, "Settings link only when denied")
        app.buttons["Done"].tap()
        // Shown once: relaunch without reset must not show it again.
        app.terminate()
        launch(reset: false)
        _ = app.buttons["Get started"].waitForExistence(timeout: 3)
        XCTAssertFalse(any("Find your area").waitForExistence(timeout: 6), "Area sheet is shown once only")
        shot("relaunch-no-area-sheet")
    }

    func testAreaSheet_ContinueThenDeny_ShowsOpenSettingsAndChoices() {
        app.resetAuthorizationStatus(for: .location)
        launch()
        dismissWelcomeIfShown()
        waitFor(any("Find your area"))
        button("Continue").tap()
        XCTAssertTrue(answerSystemAlert(["Don’t Allow", "Don't Allow"]), "iOS location prompt appeared")
        waitFor(button("Open iPhone Settings"), 20)
        shot("area-sheet-after-deny")
        XCTAssertTrue(any("Choose your area").exists)
        XCTAssertTrue(button("Choose an area").exists)
        XCTAssertTrue(button("Register your Organisation").exists)
        button("Open iPhone Settings").tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10), "Open iPhone Settings opens Settings")
        shot("ios-settings-opened")
        app.activate()
        // What's On shows the denied row.
        waitFor(app.buttons["Done"]).tap()
        tab("What's On")
        shot("whatson-after-deny")
        // Designed behaviour after Deny: default area + a friendly note (not an error row).
        let note = scrollTo(any("Choose an area from the list"), maxSwipes: 4)
        XCTAssertTrue(note.exists, "What's On explains location is off and offers areas")
    }

    // MARK: 2. Notifications card

    func testNotificationsCard_ContinueThenSettingsLinkWhenDenied() {
        launch()
        dismissWelcomeIfShown()
        closeAreaSheetIfShown()
        tab("Settings")
        let row = any("Reminder settings")
        waitFor(row)
        row.tap()
        waitFor(app.navigationBars["Notifications"])
        shot("notifications-screen")
        if button("Continue").waitForExistence(timeout: 5) {
            XCTAssertFalse(button("Allow notifications").exists)
            button("Continue").tap()
            XCTAssertTrue(answerSystemAlert(["Don’t Allow", "Don't Allow"]), "iOS notification prompt appeared")
            waitFor(button("Open iPhone Settings"))
            shot("notifications-denied-open-settings")
        } else {
            // Already decided in an earlier run on this simulator; the denied state must offer Settings.
            XCTAssertTrue(button("Open iPhone Settings").exists || any("Notifications are ready").exists,
                          "Notification card shows a valid state")
            shot("notifications-already-decided")
        }
    }

    // MARK: 3. Block from a listing, host page, and Unblock in Settings

    func testBlockFromListing_ThenUnblockInSettings() throws {
        launch()
        dismissWelcomeIfShown()
        closeAreaSheetIfShown()
        tab("What's On")
        shot("whatson")
        guard openFirstListing() else { throw XCTSkip("No public listing available to open (live data)") }
        shot("listing-top")
        let block = scrollTo(button("Block this"))
        XCTAssertTrue(block.exists, "Block card on the listing page")
        shot("listing-block-card")
        block.tap()
        waitFor(app.buttons["Block"].firstMatch)
        shot("block-confirmation")
        XCTAssertTrue(any("They aren’t told").exists || any("They aren't told").exists)
        XCTAssertTrue(any("that ends too").exists, "Block explains it also ends Belong")
        // iOS shows this as a popover (no Cancel button); the second choice must be offered.
        XCTAssertTrue(button("Block and report this listing").exists, "Block and report option")
        app.buttons["Block"].firstMatch.tap()
        // Back out to Settings > Blocked hosts
        if !app.buttons["Settings"].exists { app.navigationBars.buttons.firstMatch.tap() }
        tab("Settings")
        let blocked = scrollTo(any("Blocked hosts"))
        XCTAssertTrue(blocked.exists, "Settings > Privacy and safety > Blocked hosts")
        shot("settings-privacy-and-safety")
        blocked.tap()
        waitFor(button("Unblock"))
        shot("blocked-hosts-list")
        button("Unblock").tap()
        XCTAssertTrue(any("haven't blocked anyone").waitForExistence(timeout: 8) || any("haven’t blocked anyone").exists, "Empty state after Unblock")
        shot("blocked-hosts-empty")
    }

    // MARK: 3b. Block from the host page, then Unblock

    func testBlockFromHostPage_ThenUnblockInSettings() throws {
        launch()
        dismissWelcomeIfShown()
        closeAreaSheetIfShown()
        guard openFirstListing() else { throw XCTSkip("No public listing available to open (live data)") }
        let listedBy = scrollTo(button("Listed by"), maxSwipes: 10)
        guard listedBy.exists else { throw XCTSkip("Listing has no 'Listed by' panel") }
        listedBy.tap()
        sleep(2)
        shot("organiser-sheet")
        let openMember = button("Open member page")
        let seeListings = button("See organiser listings")
        guard openMember.waitForExistence(timeout: 8) || seeListings.exists else { throw XCTSkip("Organiser sheet has no host page link") }
        (openMember.exists ? openMember : seeListings).tap()
        sleep(2)
        shot("host-page")
        // Belong is a toggle: "Belong" when you don't, "Leave" when you do (signed out it asks you to sign in).
        XCTAssertTrue(button("Belong").exists || button("Leave").exists, "Belong / Leave button on the host page")
        let menu = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'More','Menu','ellipsis.circle'}")).firstMatch
        let menuButton = menu.exists ? menu : app.navigationBars.buttons.element(boundBy: app.navigationBars.buttons.count - 1)
        menuButton.tap()
        let blockItem = button("Block this")
        waitFor(blockItem)
        shot("host-page-menu")
        blockItem.tap()
        waitFor(app.buttons["Block"].firstMatch)
        shot("host-page-block-confirmation")
        app.buttons["Block"].firstMatch.tap()
        sleep(2)
        shot("host-page-after-block")
        tab("Settings")
        let blocked = scrollTo(any("Blocked hosts"))
        XCTAssertTrue(blocked.exists, "Blocked hosts row")
        blocked.tap()
        waitFor(button("Unblock"))
        shot("blocked-hosts-list-from-host-page")
        button("Unblock").tap()
        XCTAssertTrue(any("haven't blocked anyone").waitForExistence(timeout: 8) || any("haven’t blocked anyone").exists, "Empty state after Unblock")
        shot("blocked-hosts-empty-after-host-page-block")
    }

    // MARK: 4. Report flow (signed out): opens, shows email option, never submitted

    func testReportFlow_SignedOut_ShowsEmailOption() throws {
        launch()
        dismissWelcomeIfShown()
        closeAreaSheetIfShown()
        tab("What's On")
        guard openFirstListing() else { throw XCTSkip("No public listing available to open (live data)") }
        let report = scrollTo(button("Report this listing"))
        XCTAssertTrue(report.exists, "Report card")
        report.tap()
        waitFor(any("Sign in to send a private report"))
        shot("report-sheet-signed-out")
        XCTAssertTrue(any("Or email Support about this listing").exists, "Signed-out email option")
    }

    // MARK: 5. Legal text

    func testTermsAndPrivacy_ShowNewWording() {
        launch()
        dismissWelcomeIfShown()
        closeAreaSheetIfShown()
        tab("Settings")
        let terms = scrollTo(any("Terms of Use"))
        waitFor(terms).tap()
        waitFor(any("Last updated 3 December 2026"))
        let fortyEight = scrollTo(any("within 48 hours"), maxSwipes: 12)
        shot("terms")
        XCTAssertTrue(fortyEight.exists, "Terms say reports are acted on within 48 hours")
        XCTAssertTrue(any("don’t tolerate objectionable content").exists || any("don't tolerate objectionable content").exists)
        XCTAssertFalse(any("within 24 hours").exists)
        closeTopSheet()
        let privacy = scrollTo(any("Privacy Policy"))
        privacy.tap()
        waitFor(any("Last updated 6 December 2026"))
        let location = scrollTo(any("approximate location"), maxSwipes: 12)
        shot("privacy")
        XCTAssertTrue(location.exists, "Privacy policy describes the approximate location lookup")
        let belong = scrollTo(any("people who Belong with it"), maxSwipes: 12)
        XCTAssertTrue(belong.exists, "Privacy policy says private calendar dates are visible to people who Belong")
        XCTAssertFalse(any("A person on our team checks").exists, "Old 30-day deletion wording is gone")
    }

    // MARK: 6. Layout in landscape (reported, no portrait lock)

    func testLandscape_KeyScreensStayInsideTheScreen() {
        launch()
        dismissWelcomeIfShown()
        closeAreaSheetIfShown()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        sleep(1)
        let window = app.windows.firstMatch.frame
        for name in ["Home", "What's On", "Hosts", "Settings"] {
            tab(name)
            sleep(2)
            shot("landscape-\(name.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "'", with: ""))")
            XCTAssertTrue(app.buttons[name].firstMatch.isHittable, "\(name) tab bar reachable in landscape")
            let tabFrame = app.buttons[name].firstMatch.frame
            XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(tabFrame), "\(name) tab inside the window in landscape")
        }
        tab("Settings")
        let blocked = scrollTo(any("Blocked hosts"))
        if blocked.exists {
            blocked.tap()
            shot("landscape-blocked-hosts")
        }
    }

    // MARK: navigation helpers

    func openFirstListing() -> Bool {
        // Prefer the in-memory "UI Test Listing" (injected under -ccUITest). Fall back to any live card.
        for tabName in ["What's On", "Home"] {
            tab(tabName)
            sleep(3)
            if tabName == "What's On" {
                shot("listing-search-whatson")
            }
            let stub = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "UI Test Listing")).firstMatch
            if stub.waitForExistence(timeout: 8) {
                if stub.isHittable { stub.tap() } else { scrollTo(stub, maxSwipes: 6).tap() }
                if scrollTo(button("Report this listing"), maxSwipes: 8).exists { return true }
                if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
                else { closeTopSheet() }
            }
            let candidates = app.scrollViews.firstMatch.descendants(matching: .button)
                .matching(NSPredicate(format: "label MATCHES '.{26,}' AND NOT (label BEGINSWITH 'Continue') AND NOT (label CONTAINS 'Location') AND NOT (label CONTAINS 'Notification')"))
            let count = min(candidates.count, 8)
            for i in 0..<count {
                let card = candidates.element(boundBy: i)
                guard card.exists, card.isHittable else { continue }
                card.tap()
                if scrollTo(button("Report this listing"), maxSwipes: 8).exists { return true }
                // Not a listing: go back and try the next one.
                if app.navigationBars.buttons.firstMatch.exists { app.navigationBars.buttons.firstMatch.tap() }
                else { closeTopSheet() }
            }
        }
        return false
    }

    @discardableResult
    func scrollTo(_ element: XCUIElement, maxSwipes: Int = 8) -> XCUIElement {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < maxSwipes {
            app.swipeUp()
            swipes += 1
        }
        return element
    }

    func closeTopSheet() {
        for name in ["Done", "Close", "Cancel"] where app.buttons[name].firstMatch.exists {
            app.buttons[name].firstMatch.tap()
            return
        }
        app.swipeDown()
    }

    // TEMP 0030 sweep (never committed)
    func sweepLaunch(_ wallpaper: String, _ category: String?) {
        var args = ["-ccUITest", "-ccUITestReset", "-communityCalendar.wallpaperStyle", wallpaper]
        if let category { args += ["-UIPreferredContentSizeCategoryName", category] }
        app.launchArguments = args
        app.launch()
        dismissLocationIntro()
    }

    /// First run on a fresh simulator shows "Find your area" (Continue) and then the iPhone location prompt.
    func dismissLocationIntro() {
        let cont = app.buttons["Continue"]
        if cont.waitForExistence(timeout: 6) {
            cont.tap()
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            for name in ["Don\u{2019}t Allow", "Don't Allow", "Allow While Using App"] {
                let b = springboard.alerts.buttons[name]
                if b.waitForExistence(timeout: 3) { b.tap(); break }
            }
            sleep(1)
        }
    }

    func toTop() { for _ in 0..<5 { app.swipeDown() } }

    func closeAny() {
        for name in ["Done", "Close", "Cancel"] where app.buttons[name].firstMatch.exists && app.buttons[name].firstMatch.isHittable {
            app.buttons[name].firstMatch.tap(); sleep(1); return
        }
        let back = app.navigationBars.buttons.firstMatch
        if back.exists && back.isHittable { back.tap(); sleep(1); return }
        app.swipeDown(); sleep(1)
    }

    func scrollShots(_ name: String, _ n: Int = 2) {
        shot(name + "-top")
        for i in 1...n { app.swipeUp(); sleep(1); shot(name + "-scroll\(i)") }
        for _ in 0..<n { app.swipeDown() }
    }

    func runSweep(_ wallpaper: String, _ category: String?) {
        sweepLaunch(wallpaper, category)
        if app.buttons["Get started"].waitForExistence(timeout: 12) { shot("welcome"); app.buttons["Get started"].tap() }
        if app.buttons["Done"].waitForExistence(timeout: 4) { shot("area-sheet"); app.buttons["Done"].tap(); sleep(1) }
        dismissLocationIntro()
        for t in ["Home", "What's On", "Create", "Hosts"] {
            let b = app.buttons[t].firstMatch
            if b.waitForExistence(timeout: 6) { b.tap(); sleep(3); scrollShots("tab-" + t.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: " ", with: "")) }
        }
        let st = app.buttons["Settings"].firstMatch
        if st.waitForExistence(timeout: 6) { st.tap(); sleep(2) }
        scrollShots("tab-Settings", 3)
        for row in ["My Calendar", "Create an Organisation", "My engagements", "Reminder settings", "App wallpaper", "Card colour", "Blocked hosts", "Contact", "Terms", "Privacy"] {
            toTop()
            let el = scrollTo(button(row), maxSwipes: 10)
            if el.exists && el.isHittable {
                el.tap(); sleep(2)
                scrollShots("settings-" + row.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "'", with: ""), 1)
                closeAny()
                if !app.buttons["Settings"].firstMatch.isHittable { closeAny() }
            }
        }
        // listing -> organiser sheet -> member page
        if let h = Optional(app.buttons["Home"].firstMatch), h.exists { h.tap(); sleep(2) }
        if openFirstListing() {
            toTop()
            shot("listing-top")
            app.swipeUp(); sleep(1); shot("listing-scroll1")
            let listedBy = scrollTo(button("Listed by"), maxSwipes: 10)
            if listedBy.exists {
                listedBy.tap(); sleep(2)
                shot("organiser-sheet")
                app.swipeUp(velocity: .slow); sleep(1); shot("organiser-sheet-scrolled")
                let s = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.40))
                let e = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
                s.press(forDuration: 0.1, thenDragTo: e); sleep(1); shot("organiser-sheet-pulled")
                let om = button("Open member page"); let sl = button("See organiser listings")
                if om.exists || sl.exists {
                    (om.exists ? om : sl).tap(); sleep(3)
                    scrollShots("member-page", 2)
                    let cal = button("Calendar")
                    if cal.exists && cal.isHittable { cal.tap(); sleep(2); shot("member-calendar-sheet"); closeAny() }
                }
            }
        }
    }

    func testZ0030_Sweep_Photo() { runSweep("beachPohutukawa", nil) }
    func testZ0030_Sweep_PhotoLargeType() { runSweep("beachPohutukawa", "UICTContentSizeCategoryAccessibilityL") }
    func testZ0030_Sweep_Original() { runSweep("ornament", nil) }

    func testZ0030_Quick() {
        sweepLaunch("beachPohutukawa", nil)
        if app.buttons["Get started"].waitForExistence(timeout: 12) { app.buttons["Get started"].tap() }
        if app.buttons["Done"].waitForExistence(timeout: 4) { app.buttons["Done"].tap(); sleep(1) }
        app.buttons["Settings"].firstMatch.tap(); sleep(2)
        let el = scrollTo(button("Blocked hosts"), maxSwipes: 10)
        if el.exists { el.tap(); sleep(2); shot("q-blocked-hosts"); app.swipeUp(); sleep(1); shot("q-blocked-hosts-scrolled"); closeAny() }
        app.buttons["What's On"].firstMatch.tap(); sleep(3); shot("q-whatson-top")
        app.buttons["Settings"].firstMatch.tap(); sleep(2)
        for _ in 0..<2 { app.swipeUp() }; sleep(1); shot("q-settings-scrolled")
        if openFirstListing() {
            let listedBy = scrollTo(button("Listed by"), maxSwipes: 10)
            if listedBy.exists {
                listedBy.tap(); sleep(2); shot("q-organiser-sheet")
                app.swipeUp(velocity: .slow); sleep(1); shot("q-organiser-sheet-scrolled")
            }
        }
    }

    func testZ0030_Notices() {
        app.launchArguments = ["-ccUITest", "-ccUITestReset", "-ccUITestNotices", "-communityCalendar.wallpaperStyle", "beachPohutukawa"]
        app.launch()
        if app.buttons["Get started"].waitForExistence(timeout: 12) { app.buttons["Get started"].tap() }
        if app.buttons["Done"].waitForExistence(timeout: 4) { app.buttons["Done"].tap(); sleep(1) }
        dismissLocationIntro()
        app.buttons["Home"].firstMatch.tap(); sleep(3)
        app.swipeUp(); sleep(1)
        shot("n-home-notices")
        let notice = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Notice from")).firstMatch
        if notice.waitForExistence(timeout: 6) {
            if !notice.isHittable { app.swipeDown(); sleep(1) }
            shot("n-home-notices-top")
            notice.tap(); sleep(2); shot("n-notice-opened")
        }
    }

    // TEMPORARY 0032 checks (not committed)
    func bellButton() -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notifications' OR label CONTAINS 'new notifications'")).firstMatch
    }

    func testZ0032_Bell() {
        sweepLaunch("beachPohutukawa", nil)
        if app.buttons["Get started"].waitForExistence(timeout: 12) { app.buttons["Get started"].tap() }
        if app.buttons["Done"].waitForExistence(timeout: 4) { app.buttons["Done"].tap(); sleep(1) }
        dismissLocationIntro()
        app.buttons["Settings"].firstMatch.tap(); sleep(2)
        shot("bell-01-rest")
        print("[bell] rest exists=\(bellButton().exists) hittable=\(bellButton().isHittable)")
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 2.0)
        shot("bell-02-during-scroll-down")
        sleep(3)
        shot("bell-03-after-scroll-stopped")
        let up1 = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let up2 = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        up1.press(forDuration: 0.05, thenDragTo: up2, withVelocity: .slow, thenHoldForDuration: 1.5)
        shot("bell-04-scrolling-up")
        sleep(3)
        shot("bell-05-settled")
        // pushed page: Blocked hosts
        toTop()
        let el = scrollTo(button("Blocked hosts"), maxSwipes: 10)
        if el.exists { el.tap(); sleep(2); shot("pushed-blocked-hosts") }
    }

    func testZ0032_BelongOnSheet() {
        sweepLaunch("beachPohutukawa", nil)
        if app.buttons["Get started"].waitForExistence(timeout: 12) { app.buttons["Get started"].tap() }
        if app.buttons["Done"].waitForExistence(timeout: 4) { app.buttons["Done"].tap(); sleep(1) }
        dismissLocationIntro()
        if openFirstListing() {
            let listedBy = scrollTo(button("Listed by"), maxSwipes: 10)
            if listedBy.exists {
                listedBy.tap(); sleep(2)
                shot("sheet-01-top")
                app.swipeUp(); sleep(1)
                shot("sheet-02-scrolled-belong")
                let belong = button("Belong")
                print("[belong] exists=\(belong.exists) enabled=\(belong.isEnabled)")
                if belong.exists && belong.isEnabled {
                    belong.tap(); sleep(2); shot("sheet-03-after-belong-tap")
                }
            }
        }
    }

    func testZ0032_Original() { runSweep("ornament", nil) }
}
