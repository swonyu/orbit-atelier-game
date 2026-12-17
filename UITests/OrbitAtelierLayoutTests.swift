import XCTest

extension OrbitAtelierUITests {
    func testOnboardingReadabilityAndBackNavigation() throws {
        app.terminate()
        app.launchArguments = ["-ui-reset"]
        app.launch()
        let next = app.buttons["onboardContinue"]
        XCTAssertTrue(next.waitForExistence(timeout: 5))
        reveal(next, in: app.scrollViews.firstMatch)
        try audit([.contrast, .hitRegion, .sufficientElementDescription, .trait, .textClipped],
                  named: "onboarding-first-page")
        capture("onboarding-first-page")
        next.tap()
        let back = app.buttons["onboardBack"]
        reveal(back, in: app.scrollViews.firstMatch)
        try audit([.contrast, .hitRegion, .sufficientElementDescription, .trait, .textClipped],
                  named: "onboarding-second-page")
        back.tap()
        XCTAssertTrue(app.staticTexts["1 / 3"].exists)
        for page in 1...3 {
            reveal(next, in: app.scrollViews.firstMatch)
            XCTAssertTrue(app.staticTexts["\(page) / 3"].exists)
            next.tap()
        }
        XCTAssertTrue(app.buttons["launch"].waitForExistence(timeout: 5))
        app.launchArguments = []
    }

    func testReadyAtlasSettingsAndPrivacyReadability() throws {
        let audits: XCUIAccessibilityAuditType = [
            .contrast, .dynamicType, .hitRegion,
            .sufficientElementDescription, .trait, .textClipped
        ]
        try audit(audits, named: "ready")
        capture("readability-ready")
        app.buttons["openStages"].tap()
        XCTAssertTrue(app.buttons["stage_0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["stage_0"].isEnabled)
        XCTAssertFalse(app.buttons["stage_1"].isEnabled)
        try audit(audits, named: "atlas")
        capture("readability-atlas")
        app.buttons["closeStages"].tap()
        app.buttons["openSettings"].tap()
        XCTAssertTrue(app.switches["soundToggle"].waitForExistence(timeout: 5))
        try audit(audits, named: "settings")
        capture("readability-settings")
        let privacy = app.buttons["Privacy & local saves"]
        reveal(privacy, in: app.collectionViews.firstMatch)
        privacy.tap()
        XCTAssertTrue(app.staticTexts["A private little universe"].waitForExistence(timeout: 5))
        try audit(audits, named: "privacy")
        capture("readability-privacy")
    }

    func testResetRequiresConfirmationAndPreservesPreferences() throws {
        app.buttons["routeGuide"].tap()
        app.buttons["launch"].tap()
        XCTAssertTrue(app.buttons["nextStage"].waitForExistence(timeout: 10))
        capture("first-dock-before-reset")
        app.buttons["nextStage"].tap()
        app.buttons["openSettings"].tap()
        toggleSetting("soundToggle", to: false)
        let reset = app.buttons["Reset progress"]
        reveal(reset, in: app.collectionViews.firstMatch)
        reset.tap()
        let confirmation = app.alerts["Reset all stage progress and medals?"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        XCTAssertTrue(confirmation.buttons["Keep my progress"].exists)
        XCTAssertTrue(confirmation.buttons["Reset progress"].exists)
        capture("reset-confirmation")
        confirmation.buttons["Keep my progress"].tap()
        XCTAssertFalse(confirmation.exists)
        app.buttons["closeSettings"].tap()
        app.buttons["openStages"].tap()
        XCTAssertTrue(app.staticTexts["1 of 24 safe arrivals · 3 medals"].waitForExistence(timeout: 5))
        app.buttons["closeStages"].tap()
        app.buttons["openSettings"].tap()
        reveal(reset, in: app.collectionViews.firstMatch)
        reset.tap()
        XCTAssertTrue(confirmation.waitForExistence(timeout: 3))
        let confirm = confirmation.buttons["Reset progress"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()
        XCTAssertFalse(confirmation.exists)
        // Reopen at the top before inspecting a row that may have been recycled
        // while scrolling to Reset at the largest Dynamic Type size.
        app.buttons["closeSettings"].tap()
        app.buttons["openSettings"].tap()
        let sound = app.switches["soundToggle"]
        XCTAssertTrue(sound.waitForExistence(timeout: 5))
        reveal(sound, in: app.collectionViews.firstMatch, startingDirection: .down)
        XCTAssertEqual(sound.value as? String, "0")
        app.buttons["closeSettings"].tap()
        app.buttons["openStages"].tap()
        XCTAssertTrue(app.staticTexts["0 of 24 safe arrivals · 0 medals"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["stage_1"].isEnabled)
        capture("reset-completed-atlas")
    }

    // Run only with the dedicated simulator's content size set to the largest
    // accessibility category. The runner records and restores that setting.
    func testLargeTextTouchAndOutsideCraftScrolling() throws {
        let scrollView = app.scrollViews.firstMatch
        XCTAssertTrue(scrollView.waitForExistence(timeout: 5))
        let field = app.otherElements["flightField"]
        XCTAssertTrue(field.exists)
        // Reveal enough of the board for a meaningful scroll that both starts
        // and ends on it, even when the preceding text fills the viewport.
        for _ in 0..<6 {
            let visible = visibleFieldFrame(field, in: scrollView)
            if visible.width >= 120 && visible.height >= 160 { break }
            let viewport = scrollView.frame.intersection(app.frame)
            scroll(in: scrollView, toward: field.frame.midY < viewport.midY ? .down : .up)
        }
        let originalTop = field.frame.minY
        let frame = field.frame
        let visible = visibleFieldFrame(field, in: scrollView)
        guard !visible.isNull, visible.width >= 120, visible.height >= 160 else {
            XCTFail("A visible board region is required for the outside-craft scroll: \(frame)")
            return
        }
        let swipeStartPoint = CGPoint(x: visible.maxX - 8, y: visible.maxY - 8)
        let swipeEndPoint = CGPoint(x: swipeStartPoint.x,
                                    y: max(visible.minY + 8, swipeStartPoint.y - 180))
        XCTAssertTrue(visible.contains(swipeStartPoint))
        XCTAssertTrue(visible.contains(swipeEndPoint))
        let initialCraft = stageOnePullPoints(in: frame).craft
        let initialScale = min(frame.width / 360, frame.height / 520)
        XCTAssertGreaterThan(abs(swipeStartPoint.x - initialCraft.x), 65 * initialScale,
                             "The scroll must start outside the craft's aim radius")
        coordinate(at: swipeStartPoint).press(forDuration: 0.05,
                                             thenDragTo: coordinate(at: swipeEndPoint))
        XCTAssertLessThan(field.frame.minY, originalTop - 20,
                          "A touch outside the craft must scroll the accessibility layout")
        XCTAssertTrue(app.buttons["launch"].exists)
        XCTAssertFalse(app.buttons["pause"].exists)
        capture("large-text-outside-craft-scroll")

        // Navigate until both actual gesture endpoints are visible, rather
        // than assuming one scroll always exposes them at every text size.
        for _ in 0..<6 {
            let points = stageOnePullPoints(in: field.frame)
            let visible = visibleFieldFrame(field, in: scrollView)
            if visible.contains(points.craft) && visible.contains(points.pull) { break }
            let viewport = scrollView.frame.intersection(app.frame).insetBy(dx: 2, dy: 2)
            scroll(in: scrollView, toward: points.pull.y > viewport.maxY ? .up : .down)
        }
        let points = stageOnePullPoints(in: field.frame)
        let launchRegion = visibleFieldFrame(field, in: scrollView)
        XCTAssertTrue(launchRegion.contains(points.craft), "The craft must be visible before pulling")
        XCTAssertTrue(launchRegion.contains(points.pull), "The final pull point must stay on the visible board")
        coordinate(at: points.craft).press(forDuration: 0.08,
                                          thenDragTo: coordinate(at: points.pull))
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout: 2)
                      || app.buttons["retry"].exists || app.buttons["nextStage"].exists,
                      "A valid craft pull must launch instead of scrolling")
        capture("large-text-native-touch")
        let retry = app.buttons["retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20), "The native flight must reach a terminal state")
        let outcome = app.scrollViews["flightOutcomeScroll"]
        XCTAssertTrue(outcome.waitForExistence(timeout: 5))
        reveal(outcome, in: scrollView)
        reveal(retry, in: outcome)
        capture("large-text-result-controls")
        retry.tap()
        let launch = app.buttons["launch"]
        XCTAssertTrue(launch.waitForExistence(timeout: 5))
        reveal(launch, in: scrollView)
        XCTAssertGreaterThanOrEqual(launch.frame.height, 44)
        capture("large-text-retry-ready")
    }

    private func visibleFieldFrame(_ field: XCUIElement, in scrollView: XCUIElement) -> CGRect {
        field.frame.intersection(scrollView.frame).intersection(app.frame).insetBy(dx: 2, dy: 2)
    }

    private func stageOnePullPoints(in frame: CGRect) -> (craft: CGPoint, pull: CGPoint) {
        let scale = min(frame.width / 360, frame.height / 520)
        let originX = frame.minX + (frame.width - 360 * scale) / 2
        let originY = frame.minY + (frame.height - 520 * scale) / 2
        return (
            CGPoint(x: originX + 68 * scale, y: originY + 448 * scale),
            CGPoint(x: originX + 50 * scale, y: originY + 510 * scale)
        )
    }
}
