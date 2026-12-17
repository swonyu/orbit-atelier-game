import XCTest
@testable import OrbitAtelier

@MainActor final class AtelierModelTests: XCTestCase {
    private var suite = ""
    private var storage: UserDefaults!
    override func setUp() async throws {
        suite = "OrbitAtelierTests.\(UUID().uuidString)"
        storage = UserDefaults(suiteName: suite)!
    }
    override func tearDown() async throws {
        storage.removePersistentDomain(forName: suite)
        storage = nil
    }
    func testFlightRestoresPausedAtExactStateAndContinuesToDock() {
        let first = AtelierModel(defaults: storage)
        first.finishOnboarding()
        first.alignGuide()
        first.launch()
        for _ in 0..<40 { first.tick() }
        first.pause()
        let expected = first.engine?.state
        let restored = AtelierModel(defaults: storage)
        XCTAssertFalse(restored.showOnboarding)
        XCTAssertEqual(restored.phase, .paused)
        XCTAssertEqual(restored.engine?.state, expected)
        for _ in 0..<30 { restored.tick() }
        XCTAssertEqual(restored.engine?.state, expected)
        restored.resume()
        for _ in 0..<400 { restored.tick() }
        XCTAssertEqual(restored.phase, .won)
        XCTAssertEqual(restored.medals[0], 3)
        XCTAssertEqual(restored.unlocked, 1)
    }
    func testFlyingSaveRestoresPausedWithoutAdvancingOffscreen() {
        let first = AtelierModel(defaults: storage)
        first.finishOnboarding()
        first.alignGuide(); first.launch()
        for _ in 0..<35 { first.tick() }
        first.save()
        let restored = AtelierModel(defaults: storage)
        XCTAssertEqual(restored.phase, .paused)
        XCTAssertEqual(restored.engine?.state, first.engine?.state)
    }
    func testAllGuidedStagesSaveSeventyTwoMedals() {
        let model = AtelierModel(defaults: storage)
        model.finishOnboarding()
        model.settings.sound = false
        model.settings.haptics = false
        for index in Stage.all.indices {
            model.selectStage(index)
            model.alignGuide(); model.launch()
            for _ in 0..<400 { model.tick() }
            XCTAssertEqual(model.phase, .won, "stage \(index+1)")
            XCTAssertEqual(model.medals[index], 3)
        }
        let restored = AtelierModel(defaults: storage)
        XCTAssertEqual(restored.totalMedals, 72)
        XCTAssertEqual(restored.completed, 24)
        XCTAssertEqual(restored.unlocked, 23)
        XCTAssertEqual(restored.phase, .won)
    }
    func testLockedSelectionRetryAndResetKeepSettings() {
        let model = AtelierModel(defaults: storage)
        model.selectStage(20)
        XCTAssertEqual(model.stageIndex, 0)
        model.settings.sound = false
        model.settings.haptics = false
        model.settings.reduceMotion = true
        model.settings.highContrast = true
        model.alignGuide(); model.launch()
        for _ in 0..<400 { model.tick() }
        model.next()
        XCTAssertEqual(model.stageIndex, 1)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.phase, .ready)
        model.resetProgress()
        XCTAssertEqual(model.completed, 0)
        XCTAssertEqual(model.unlocked, 0)
        XCTAssertEqual(model.stageIndex, 0)
        let restored = AtelierModel(defaults: storage)
        XCTAssertFalse(restored.settings.sound)
        XCTAssertFalse(restored.settings.haptics)
        XCTAssertTrue(restored.settings.reduceMotion)
        XCTAssertTrue(restored.settings.highContrast)
    }
    func testPreviewReportsRouteOutcomeAndSparkCount() {
        let model = AtelierModel(defaults: storage)
        model.alignGuide()
        XCTAssertTrue(model.previewDocks)
        XCTAssertEqual(model.previewSparkCount, 3)
        model.setAngle(180)
        XCTAssertFalse(model.previewDocks)
        XCTAssertTrue(model.previewSummary.contains("misses"))
    }

    private func silentModel() -> AtelierModel {
        let model = AtelierModel(defaults: storage)
        model.settings.sound = false
        model.settings.haptics = false
        return model
    }

    func testReturningToCraftDisarmsThePull() {
        let model = silentModel()
        let start = model.stage.start
        let id = UUID()
        XCTAssertTrue(model.beginAim(id: id, from: start))
        model.updateAim(id: id, at: start + Vec(-20, 60))
        XCTAssertTrue(model.dragActive)
        model.updateAim(id: id, at: start + Vec(0, 4))
        XCTAssertFalse(model.dragActive)
        model.endAim(id: id, at: start + Vec(0, 4))
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.attempts, 0)
    }

    func testFinalReleaseInDeadZoneCancelsWithoutAChangeCallback() {
        let model = silentModel()
        let start = model.stage.start
        let id = UUID()
        XCTAssertTrue(model.beginAim(id: id, from: start))
        model.updateAim(id: id, at: start + Vec(-20, 60))
        model.endAim(id: id, at: start)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.attempts, 0)
        XCTAssertFalse(model.dragActive)
    }

    func testReleaseUsesFinalPositionAndLaunchesOnlyOnce() throws {
        let model = silentModel()
        let start = model.stage.start
        let id = UUID()
        XCTAssertTrue(model.beginAim(id: id, from: start))
        model.updateAim(id: id, at: start + Vec(-20, 60))
        model.endAim(id: id, at: start + Vec(-35, 80))
        let flight = try XCTUnwrap(model.engine)
        XCTAssertEqual(model.phase, .flying)
        XCTAssertEqual(flight.velocity.x, 77, accuracy: 1e-9)
        XCTAssertEqual(flight.velocity.y, -176, accuracy: 1e-9)
        XCTAssertEqual(model.attempts, 1)
        XCTAssertFalse(model.dragActive)
        model.endAim(id: id, at: start + Vec(-35, 80))
        XCTAssertEqual(model.attempts, 1)
        XCTAssertEqual(model.engine?.state, flight.state)
    }

    func testOffCraftOriginCannotCreateAnAimSession() {
        let model = silentModel()
        let start = model.stage.start
        let id = UUID()
        XCTAssertFalse(model.beginAim(id: id, from: start + Vec(100, 0)))
        model.updateAim(id: id, at: start + Vec(-20, 60))
        model.endAim(id: id, at: start + Vec(-20, 60))
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.attempts, 0)
        XCTAssertFalse(model.dragActive)
    }

    func testCancelledGestureCannotRearmAndCannotCancelANewerGesture() {
        let model = silentModel()
        let start = model.stage.start
        let pull = start + Vec(-20, 60)
        let oldID = UUID()
        XCTAssertTrue(model.beginAim(id: oldID, from: start))
        model.updateAim(id: oldID, at: pull)
        model.cancelAim(id: oldID)
        // Late native events from the same physical drag cannot recreate it.
        model.updateAim(id: oldID, at: pull + Vec(-10, 10))
        model.endAim(id: oldID, at: pull)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.attempts, 0)
        XCTAssertFalse(model.dragActive)

        let newID = UUID()
        XCTAssertTrue(model.beginAim(id: newID, from: start))
        model.updateAim(id: newID, at: pull)
        model.cancelAim(id: oldID)
        model.updateAim(id: oldID, at: start)
        model.endAim(id: oldID, at: start)
        XCTAssertTrue(model.dragActive)
        model.endAim(id: newID, at: pull)
        XCTAssertEqual(model.phase, .flying)
        XCTAssertEqual(model.attempts, 1)
    }

    func testPauseAndRetryInvalidateLaterEventsFromTheSameGesture() {
        let model = silentModel()
        let start = model.stage.start
        let pull = start + Vec(-20, 60)
        let pausedID = UUID()
        XCTAssertTrue(model.beginAim(id: pausedID, from: start))
        model.updateAim(id: pausedID, at: pull)
        model.pause()
        model.updateAim(id: pausedID, at: pull)
        model.endAim(id: pausedID, at: pull)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.attempts, 0)
        XCTAssertFalse(model.dragActive)

        let retriedID = UUID()
        XCTAssertTrue(model.beginAim(id: retriedID, from: start))
        model.updateAim(id: retriedID, at: pull)
        model.retry()
        model.updateAim(id: retriedID, at: pull)
        model.endAim(id: retriedID, at: pull)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertNil(model.engine)
        XCTAssertEqual(model.attempts, 0)
        XCTAssertFalse(model.dragActive)
    }

    func testRestoredMaximumAttemptCountDoesNotOverflowOnLaunch() throws {
        let first = silentModel()
        first.finishOnboarding()
        let key = "orbit.atelier.session.v1"
        let data = try XCTUnwrap(storage.data(forKey: key))
        var saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        saved["attempts"] = Int.max
        storage.set(try JSONSerialization.data(withJSONObject: saved), forKey: key)

        let restored = AtelierModel(defaults: storage)
        XCTAssertEqual(restored.attempts, Int.max)
        restored.launch()
        XCTAssertEqual(restored.phase, .flying)
        XCTAssertNotNil(restored.engine)
        XCTAssertEqual(restored.attempts, Int.max)
        let reopened = AtelierModel(defaults: storage)
        XCTAssertEqual(reopened.phase, .paused)
        XCTAssertEqual(reopened.attempts, Int.max)
    }
}
