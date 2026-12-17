import XCTest
@testable import OrbitAtelier

@MainActor final class AtelierRewardedGameplayTests: XCTestCase {
    private var suite = ""
    private var storage: UserDefaults!

    override func setUp() async throws {
        suite = "OrbitAtelierRewardedGameplay.\(UUID().uuidString)"
        storage = UserDefaults(suiteName: suite)!
    }

    override func tearDown() async throws {
        storage.removePersistentDomain(forName: suite)
        storage = nil
    }

    #if DEBUG
    private func model(mode: AtelierRewardedMode = .localMock(),
                       provider: AtelierMockRewardedProvider) -> AtelierModel {
        let model = AtelierModel(defaults: storage, rewardedMode: mode,
                                 rewardedProvider: provider)
        model.settings.sound = false
        model.settings.haptics = false
        model.finishOnboarding()
        model.sceneActivityChanged(true)
        return model
    }

    func testDisabledDeniedAndOfflineOffersLeaveAllStagesPlayable() {
        for mode: AtelierRewardedMode in [.disabled, .localMock(denied: true),
                                          .localMock(offline: true)] {
            storage.removePersistentDomain(forName: suite)
            let provider = AtelierMockRewardedProvider()
            let game = model(mode: mode, provider: provider)
            XCTAssertFalse(game.rewardedCosmetics.beginOptionalPreview())
            XCTAssertEqual(provider.loadCount, 0)
            for stage in Stage.all.indices {
                game.selectStage(stage)
                game.alignGuide()
                XCTAssertTrue(game.previewDocks)
                game.launch()
                for _ in 0..<400 { game.tick() }
                XCTAssertEqual(game.phase, .won, "Ungated stage \(stage + 1)")
                XCTAssertEqual(game.medals[stage], 3)
            }
            XCTAssertEqual(game.completed, 24)
            XCTAssertEqual(game.totalMedals, 72)
            XCTAssertEqual(provider.loadCount, 0)
            XCTAssertFalse(game.rewardedCosmetics.roseTrailUnlocked)
        }
    }

    func testOptionalRewardPreservesPausedFlightAndMotionPreferences() throws {
        let provider = AtelierMockRewardedProvider()
        let game = model(provider: provider)
        game.settings.reduceMotion = true
        game.settings.highContrast = true
        game.alignGuide()
        game.launch()
        for _ in 0..<40 { game.tick() }
        game.pause()
        let savedFlight = game.engine?.state
        XCTAssertTrue(game.rewardedCosmetics.beginOptionalPreview())
        let token = try XCTUnwrap(game.rewardedCosmetics.attemptToken)
        provider.simulateClick(token: token)
        XCTAssertFalse(game.rewardedCosmetics.roseTrailUnlocked)
        provider.simulateEarned(token: token)
        provider.simulateDismissed(token: token)
        XCTAssertTrue(game.rewardedCosmetics.roseTrailUnlocked)
        XCTAssertEqual(game.phase, .paused)
        XCTAssertEqual(game.engine?.state, savedFlight)
        XCTAssertEqual(game.totalMedals, 0)
        XCTAssertTrue(game.settings.reduceMotion)
        XCTAssertTrue(game.settings.highContrast)
        game.resume()
        for _ in 0..<400 { game.tick() }
        XCTAssertEqual(game.phase, .won)
        XCTAssertEqual(game.medals[0], 3)
    }

    func testRetryResetAndRelaunchRetainEarnedCosmeticAndPreferences() throws {
        let provider = AtelierMockRewardedProvider()
        let game = model(provider: provider)
        game.settings.reduceMotion = true
        game.settings.highContrast = true
        game.alignGuide()
        game.launch()
        for _ in 0..<400 { game.tick() }
        XCTAssertTrue(game.rewardedCosmetics.beginOptionalPreview())
        let token = try XCTUnwrap(game.rewardedCosmetics.attemptToken)
        provider.simulateEarned(token: token)
        provider.simulateDismissed(token: token)
        game.rewardedCosmetics.toggleRoseTrail(false)
        game.retry()
        XCTAssertEqual(game.medals[0], 3)
        XCTAssertTrue(game.rewardedCosmetics.roseTrailUnlocked)
        game.resetProgress()
        XCTAssertEqual(game.totalMedals, 0)
        XCTAssertEqual(game.unlocked, 0)
        XCTAssertEqual(game.phase, .ready)
        let restored = AtelierModel(defaults: storage, rewardedMode: .disabled)
        XCTAssertTrue(restored.rewardedCosmetics.roseTrailUnlocked)
        XCTAssertFalse(restored.rewardedCosmetics.useRoseTrail)
        XCTAssertFalse(restored.rewardedCosmetics.isLocalPreviewEnabled)
        XCTAssertEqual(restored.completed, 0)
        XCTAssertFalse(restored.settings.sound)
        XCTAssertFalse(restored.settings.haptics)
        XCTAssertTrue(restored.settings.reduceMotion)
        XCTAssertTrue(restored.settings.highContrast)
    }

    func testRetryAndBackgroundInvalidatePendingOffersWithoutAutomaticPlay() throws {
        let provider = AtelierMockRewardedProvider(automaticallyLoads: false)
        let game = model(provider: provider)
        XCTAssertTrue(game.rewardedCosmetics.beginOptionalPreview())
        let cancelled = try XCTUnwrap(game.rewardedCosmetics.attemptToken)
        game.retry()
        provider.simulateLoaded(token: cancelled)
        provider.simulateEarned(token: cancelled)
        XCTAssertEqual(game.phase, .ready)
        XCTAssertFalse(game.rewardedCosmetics.roseTrailUnlocked)
        game.alignGuide()
        game.launch()
        for _ in 0..<35 { game.tick() }
        game.pause()
        let savedFlight = game.engine?.state
        XCTAssertTrue(game.rewardedCosmetics.beginOptionalPreview())
        let backgrounded = try XCTUnwrap(game.rewardedCosmetics.attemptToken)
        game.sceneActivityChanged(false)
        provider.simulateLoaded(token: backgrounded)
        provider.simulatePresented(token: backgrounded)
        provider.simulateEarned(token: backgrounded)
        game.sceneActivityChanged(true)
        XCTAssertEqual(game.phase, .paused)
        XCTAssertEqual(game.engine?.state, savedFlight)
        XCTAssertNil(game.rewardedCosmetics.attemptToken)
        XCTAssertFalse(game.rewardedCosmetics.previewPresented)
        XCTAssertFalse(game.rewardedCosmetics.roseTrailUnlocked)
        XCTAssertEqual(game.totalMedals, 0)
    }
    #endif
}
