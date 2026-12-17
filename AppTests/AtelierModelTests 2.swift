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
}
