import XCTest

@MainActor
final class OrbitAtelierUITests: XCTestCase {
    let app = XCUIApplication()

    @MainActor
    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-reset"]
        app.launch()
        for _ in 0..<3 {
            let next = app.buttons["onboardContinue"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            reveal(next, in: app.scrollViews.firstMatch)
            next.tap()
        }
        XCTAssertTrue(app.buttons["launch"].waitForExistence(timeout: 5))
        app.launchArguments = []
    }

    func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // Curated screenshots must not catch a button label cross-fade. Compare
    // native captures without editing them, and keep the final original PNG.
    func captureSettled(_ name: String) {
        var previous = app.screenshot()
        var identicalFrames = 0
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval: 0.25)
            let current = app.screenshot()
            identicalFrames = current.pngRepresentation == previous.pngRepresentation
                ? identicalFrames + 1 : 0
            if identicalFrames >= 2 {
                let shot = XCTAttachment(screenshot: current)
                shot.name = name
                shot.lifetime = .keepAlways
                add(shot)
                return
            }
            previous = current
        }
        capture(name + "-unsettled-review-only")
        XCTFail("The static screen did not settle for a faithful capture: \(name)")
    }

    func attachText(_ text: String, named name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func audit(_ types: XCUIAccessibilityAuditType, named name: String) throws {
        attachText(app.debugDescription, named: "\(name)-before-audit-hierarchy")
        capture("\(name)-before-audit")
        let previousContinueAfterFailure = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previousContinueAfterFailure }
        var issueNumber = 0
        try app.performAccessibilityAudit(for: types) { issue in
            issueNumber += 1
            self.attachText("""
                Audit type: \(String(describing: issue.auditType))
                Audit raw value: \(issue.auditType.rawValue)
                Summary: \(issue.compactDescription)
                Details: \(issue.detailedDescription)
                Element: \(issue.element?.debugDescription ?? "No element supplied")
                Issue: \(issue.debugDescription)
                """, named: "\(name)-audit-issue-\(issueNumber)")
            return false // Record every issue as a failure; suppress none.
        }
    }

    enum ScrollDirection: Equatable { case up, down }

    func coordinate(at point: CGPoint) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: .zero).withOffset(
            CGVector(dx: point.x - app.frame.minX, dy: point.y - app.frame.minY)
        )
    }

    func scroll(in container: XCUIElement, toward direction: ScrollDirection) {
        let viewport = container.frame.intersection(app.frame).insetBy(dx: 12, dy: 24)
        guard !viewport.isNull, viewport.width > 20, viewport.height > 80 else {
            XCTFail("Scroll container has no usable visible area: \(container.debugDescription)")
            return
        }
        // Stay inside this container, at its margin, away from the craft and sliders.
        let x = viewport.minX + 8
        let upper = viewport.minY + viewport.height * 0.25
        let lower = viewport.minY + viewport.height * 0.75
        let start = CGPoint(x: x, y: direction == .up ? lower : upper)
        let end = CGPoint(x: x, y: direction == .up ? upper : lower)
        coordinate(at: start).press(forDuration: 0.05, thenDragTo: coordinate(at: end))
    }

    func reveal(_ element: XCUIElement, in container: XCUIElement,
                startingDirection: ScrollDirection = .up) {
        if element.exists && element.isHittable { return }
        XCTAssertTrue(container.waitForExistence(timeout: 3), "Expected a scroll container")
        for _ in 0..<8 {
            if element.exists && element.isHittable { return }
            let viewport = container.frame.intersection(app.frame)
            var direction = startingDirection
            if element.exists {
                let target = element.frame
                if !target.isNull && !target.isEmpty {
                    direction = target.midY < viewport.midY ? .down : .up
                }
            }
            scroll(in: container, toward: direction)
        }
        XCTAssertTrue(element.exists && element.isHittable,
                      "Control must remain reachable in its container: \(element.identifier)")
    }

    func toggleSetting(_ identifier: String, to isOn: Bool) {
        let row = app.switches.matching(identifier: identifier).firstMatch
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        reveal(row, in: form)
        // Some runtimes expose a row-wide Switch containing the native switch;
        // others put the identifier directly on the native switch.
        let nested = row.switches.firstMatch
        let control = nested.exists ? nested : row
        reveal(control, in: form)
        XCTAssertTrue(control.isHittable)
        XCTAssertEqual(row.value as? String, isOn ? "0" : "1",
                       "Toggle precondition must match the reset defaults")
        control.tap()
        XCTAssertEqual(row.value as? String, isOn ? "1" : "0",
                       "The UI tap must change \(identifier) before testing persistence")
    }

    func assertSetting(_ identifier: String, isOn: Bool) {
        let row = app.switches.matching(identifier: identifier).firstMatch
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 5))
        reveal(row, in: form)
        XCTAssertEqual(row.value as? String, isOn ? "1" : "0")
    }

    func testGuideProgressionAcrossEveryStage() throws {
        captureSettled("01-first-flight-ready")
        for stage in 0..<24 {
            XCTAssertTrue(app.buttons["routeGuide"].waitForExistence(timeout: 5))
            app.buttons["routeGuide"].tap()
            if stage % 6 == 2 { captureSettled("stage-\(stage+1)-route") }
            app.buttons["launch"].tap()
            XCTAssertTrue(app.buttons["nextStage"].waitForExistence(timeout: 10), "Stage \(stage+1) must dock")
            XCTAssertEqual(app.otherElements["medalResult"].label, "3 of 3 medals")
            if stage % 6 == 5 { captureSettled("chapter-\(stage/6+1)-complete") }
            app.buttons["nextStage"].tap()
        }
        XCTAssertTrue(app.staticTexts["24 of 24 safe arrivals · 72 medals"].waitForExistence(timeout: 5))
        captureSettled("complete-atlas")
        app.buttons["closeStages"].tap()
        app.terminate()
        app.launch()
        app.buttons["openStages"].tap()
        XCTAssertTrue(app.staticTexts["24 of 24 safe arrivals · 72 medals"].waitForExistence(timeout: 5))
    }

    func testPauseBackgroundTerminationRetryAndSettingsPersistence() throws {
        app.buttons["routeGuide"].tap()
        app.buttons["launch"].tap()
        app.buttons["pause"].tap()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 3))
        capture("paused-flight")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 3))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 5))
        capture("restored-flight")
        app.buttons["resume"].tap()
        XCTAssertTrue(app.buttons["nextStage"].waitForExistence(timeout: 10))
        app.buttons["retry"].tap()
        XCTAssertTrue(app.buttons["launch"].waitForExistence(timeout: 3))
        app.sliders["angleSlider"].adjust(toNormalizedSliderPosition: 1)
        app.sliders["powerSlider"].adjust(toNormalizedSliderPosition: 1)
        app.buttons["launch"].tap()
        XCTAssertTrue(app.buttons["retry"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["flightStatus"].label, "Every orbit is a sketch. Try a new line.")
        XCTAssertFalse(app.buttons["nextStage"].exists)
        capture("retry-after-lost-flight")
        app.buttons["retry"].tap()
        app.buttons["openSettings"].tap()
        toggleSetting("soundToggle", to: false)
        toggleSetting("hapticsToggle", to: false)
        toggleSetting("motionToggle", to: true)
        toggleSetting("contrastToggle", to: true)
        capture("accessibility-settings")
        app.buttons["closeSettings"].tap()
        app.terminate()
        app.launch()
        app.buttons["openSettings"].tap()
        assertSetting("soundToggle", isOn: false)
        assertSetting("hapticsToggle", isOn: false)
        assertSetting("motionToggle", isOn: true)
        assertSetting("contrastToggle", isOn: true)
    }

    func testBackgroundAutomaticallyPausesAnActiveFlight() throws {
        // A slow, vertical first-stage flight leaves time to background before
        // its terminal event. Do not tap Pause: this tests the lifecycle hook.
        app.sliders["angleSlider"].adjust(toNormalizedSliderPosition: 0.25)
        app.sliders["powerSlider"].adjust(toNormalizedSliderPosition: 0)
        app.buttons["launch"].tap()
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.staticTexts["flightStatus"].label, "Follow the arc. Your dock is the open ring.")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["flightStatus"].label, "Flight paused. Continue when you’re ready.")
        capture("automatically-paused-flight")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["resume"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pause"].exists)
    }

    func testTouchLaunchAndAccessibility() throws {
        capture("layout-default")
        let field = app.otherElements["flightField"]
        XCTAssertTrue(field.exists)
        // Stage one starts at world (68,448). Account for centered aspect-fit board.
        let frame = field.frame
        let scale = min(frame.width / 360, frame.height / 520)
        let originX = frame.minX + (frame.width - 360 * scale) / 2
        let originY = frame.minY + (frame.height - 520 * scale) / 2
        let root = app.coordinate(withNormalizedOffset: .zero)
        let start = root.withOffset(CGVector(dx: originX + 68 * scale, dy: originY + 448 * scale))
        let end = root.withOffset(CGVector(dx: originX + 50 * scale, dy: originY + 510 * scale))
        start.press(forDuration: 0.08, thenDragTo: end)
        XCTAssertTrue(app.buttons["pause"].waitForExistence(timeout: 2) || app.buttons["retry"].exists || app.buttons["nextStage"].exists)
        if app.buttons["pause"].exists { app.buttons["pause"].tap() }
        if app.buttons["retry"].exists { app.buttons["retry"].tap() }
        XCTAssertTrue(app.buttons["launch"].waitForExistence(timeout: 3))
        if #available(iOS 17.0, *) {
            try audit([.hitRegion, .sufficientElementDescription, .trait, .textClipped],
                      named: "ready-after-touch")
        }
        capture("accessible-ready-layout")
    }
}
