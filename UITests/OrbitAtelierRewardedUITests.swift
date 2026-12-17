import XCTest

extension OrbitAtelierUITests {
    private func openLocalRewardStudio(flags: [String] = []) {
        app.terminate()
        app.launchArguments = ["-ui-reset", "-ui-rewarded-mock"] + flags
        app.launch()
        for _ in 0..<3 {
            let next = app.buttons["onboardContinue"]
            XCTAssertTrue(next.waitForExistence(timeout: 5))
            reveal(next, in: app.scrollViews.firstMatch)
            next.tap()
        }
        XCTAssertTrue(app.buttons["launch"].waitForExistence(timeout: 5))
        app.launchArguments = []
        app.buttons["openSettings"].tap()
        let studio = app.buttons["openTrailStudio"]
        reveal(studio, in: app.collectionViews.firstMatch)
        studio.tap()
        XCTAssertTrue(app.staticTexts["rewardedLocalDisclosure"].waitForExistence(timeout: 5))
    }

    func testLocalRewardOptInCancelEarnAndRelaunch() throws {
        openLocalRewardStudio()
        let begin = app.buttons["startLocalRewardedPreview"]
        reveal(begin, in: app.collectionViews.firstMatch)
        begin.tap()
        let complete = app.buttons["completeLocalRewardedPreview"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["rewardedPreviewUnlocked"].exists)
        app.buttons["closeLocalRewardedPreview"].tap()
        XCTAssertTrue(begin.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["roseTrailUnlocked"].exists)
        begin.tap()
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        XCTAssertTrue(app.staticTexts["rewardedPreviewUnlocked"].waitForExistence(timeout: 5))
        capture("local-mock-reward-earned-not-store-media")
        app.buttons["doneLocalRewardedPreview"].tap()
        XCTAssertTrue(app.staticTexts["roseTrailUnlocked"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["openSettings"].tap()
        assertSetting("settingsRoseTrailToggle", isOn: true)
        XCTAssertFalse(app.buttons["openTrailStudio"].exists,
                       "Normal launch must not expose the local mock offer")
        app.buttons["closeSettings"].tap()
        app.buttons["openStages"].tap()
        XCTAssertTrue(app.staticTexts["0 of 24 safe arrivals · 0 medals"].waitForExistence(timeout: 5))
        app.buttons["closeStages"].tap()
        app.buttons["routeGuide"].tap()
        app.buttons["launch"].tap()
        XCTAssertTrue(app.buttons["nextStage"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.otherElements["medalResult"].label, "3 of 3 medals")
    }

    func testDeniedAndOfflineLocalOffersDoNotGateOrdinaryPlay() throws {
        for flag in ["-ui-rewarded-denied", "-ui-rewarded-offline"] {
            openLocalRewardStudio(flags: [flag])
            let begin = app.buttons["startLocalRewardedPreview"]
            reveal(begin, in: app.collectionViews.firstMatch)
            XCTAssertFalse(begin.isEnabled)
            XCTAssertFalse(app.buttons["completeLocalRewardedPreview"].exists)
            XCTAssertFalse(app.staticTexts["roseTrailUnlocked"].exists)
            app.terminate()
            app.launchArguments = ["-ui-rewarded-mock", flag]
            app.launch()
            XCTAssertTrue(app.buttons["routeGuide"].waitForExistence(timeout: 5))
            app.buttons["routeGuide"].tap()
            app.buttons["launch"].tap()
            XCTAssertTrue(app.buttons["nextStage"].waitForExistence(timeout: 10))
            XCTAssertEqual(app.otherElements["medalResult"].label, "3 of 3 medals")
        }
    }
}
