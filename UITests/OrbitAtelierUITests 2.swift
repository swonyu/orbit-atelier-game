import XCTest

final class OrbitAtelierUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-ui-reset"]
        app.launch()
        for _ in 0..<3 {
            let next = app.buttons["onboardContinue"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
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

    func testGuideProgressionAcrossEveryStage() throws {
        capture("01-first-flight-ready")
        for stage in 0..<24 {
            XCTAssertTrue(app.buttons["routeGuide"].waitForExistence(timeout: 5))
            app.buttons["routeGuide"].tap()
            if stage % 6 == 2 { capture("stage-\(stage+1)-route") }
            app.buttons["launch"].tap()
            XCTAssertTrue(app.buttons["nextStage"].waitForExistence(timeout: 10), "Stage \(stage+1) must dock")
            XCTAssertEqual(app.otherElements["medalResult"].label, "3 of 3 medals")
            if stage % 6 == 5 { capture("chapter-\(stage/6+1)-complete") }
            app.buttons["nextStage"].tap()
        }
        XCTAssertTrue(app.staticTexts["24 of 24 safe arrivals · 72 medals"].waitForExistence(timeout: 5))
        capture("complete-atlas")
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
        capture("retry-after-lost-flight")
        app.buttons["retry"].tap()
        app.buttons["openSettings"].tap()
        let sound = app.switches["soundToggle"]
        XCTAssertTrue(sound.waitForExistence(timeout: 3))
        sound.tap()
        app.switches["hapticsToggle"].tap()
        app.switches["motionToggle"].tap()
        app.switches["contrastToggle"].tap()
        capture("accessibility-settings")
        app.buttons["closeSettings"].tap()
        app.terminate()
        app.launch()
        app.buttons["openSettings"].tap()
        XCTAssertEqual(app.switches["soundToggle"].value as? String, "0")
        XCTAssertEqual(app.switches["hapticsToggle"].value as? String, "0")
        XCTAssertEqual(app.switches["motionToggle"].value as? String, "1")
        XCTAssertEqual(app.switches["contrastToggle"].value as? String, "1")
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
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait, .textClipped])
        }
        capture("accessible-ready-layout")
    }
}
