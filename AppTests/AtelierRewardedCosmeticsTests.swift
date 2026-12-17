import Foundation
import XCTest
@testable import OrbitAtelier

/// A controllable provider boundary. It records requests, performs no networking,
/// and deliberately forwards stale callbacks instead of filtering them for the app.
@MainActor private final class RecordingRewardedProvider: AtelierRewardedProvider {
    var eventHandler: (@MainActor (AtelierRewardedProviderEvent) -> Void)?
    private(set) var loadTokens: [UUID] = []
    private(set) var presentationTokens: [UUID] = []
    private(set) var cancellationTokens: [UUID] = []
    var emitsEarnedSynchronouslyWhenCancelled = false

    func load(token: UUID) { loadTokens.append(token) }
    func present(token: UUID) { presentationTokens.append(token) }
    func cancel(token: UUID) {
        cancellationTokens.append(token)
        if emitsEarnedSynchronouslyWhenCancelled {
            eventHandler?(.earned(token: token))
        }
    }
    func send(_ event: AtelierRewardedProviderEvent) { eventHandler?(event) }
}

@MainActor final class AtelierRewardedCosmeticsTests: XCTestCase {
    private var suite = ""
    private var storage: UserDefaults!

    override func setUp() async throws {
        suite = "OrbitAtelierRewardedTests.\(UUID().uuidString)"
        storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        storage.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        storage?.removePersistentDomain(forName: suite)
        storage = nil
    }

    private func assertNoUnlock(_ controller: AtelierRewardedCosmetics,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(controller.roseTrailUnlocked, file: file, line: line)
        XCTAssertFalse(controller.useRoseTrail, file: file, line: line)
        XCTAssertNil(controller.grantedReward, file: file, line: line)
        XCTAssertNil(storage.data(forKey: AtelierRewardedCosmetics.inventoryKey),
                     file: file, line: line)
    }

    private func persistedInventory() throws -> [String: Any] {
        let data = try XCTUnwrap(storage.data(forKey: AtelierRewardedCosmetics.inventoryKey))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testDefaultDisabledModeNeverConnectsOrCallsInjectedProvider() {
        let provider = RecordingRewardedProvider()
        let controller = AtelierRewardedCosmetics(defaults: storage, provider: provider)
        controller.sceneActivityChanged(true)
        XCTAssertFalse(controller.isLocalPreviewEnabled)
        XCTAssertFalse(controller.canBeginOptionalPreview)
        XCTAssertFalse(controller.beginOptionalPreview())
        XCTAssertNil(provider.eventHandler)
        let unsolicited = UUID()
        controller.receiveProviderEvent(.loaded(token: unsolicited))
        controller.receiveProviderEvent(.presented(token: unsolicited))
        controller.receiveProviderEvent(.clicked(token: unsolicited))
        controller.receiveProviderEvent(.earned(token: unsolicited))
        controller.cancelPendingOffer()
        XCTAssertTrue(provider.loadTokens.isEmpty)
        XCTAssertTrue(provider.presentationTokens.isEmpty)
        XCTAssertTrue(provider.cancellationTokens.isEmpty)
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.attemptToken)
        XCTAssertFalse(controller.previewPresented)
        assertNoUnlock(controller)
    }

    func testExplicitDisabledModeRejectsProviderEventsAndPreferenceActivation() {
        let provider = RecordingRewardedProvider()
        let controller = AtelierRewardedCosmetics(defaults: storage, mode: .disabled, provider: provider)
        controller.sceneActivityChanged(true)
        XCTAssertFalse(controller.beginOptionalPreview())
        controller.toggleRoseTrail(true)
        let token = UUID()
        for event in [AtelierRewardedProviderEvent.loaded(token: token),
                      .presented(token: token), .earned(token: token),
                      .clicked(token: token), .dismissed(token: token), .failed(token: token)] {
            controller.receiveProviderEvent(event)
        }
        XCTAssertFalse(controller.isLocalPreviewEnabled)
        XCTAssertFalse(controller.previewPresented)
        XCTAssertTrue(provider.loadTokens.isEmpty)
        XCTAssertTrue(provider.presentationTokens.isEmpty)
        XCTAssertTrue(provider.cancellationTokens.isEmpty)
        assertNoUnlock(controller)
    }

    func testMalformedOrUnsupportedInventoryDoesNotUnlockCosmetic() throws {
        let unsupported = try JSONSerialization.data(withJSONObject: [
            "version": 2, "roseTrailUnlocked": true, "useRoseTrail": true,
        ])
        for data in [Data("not a cosmetic inventory".utf8), unsupported] {
            storage.set(data, forKey: AtelierRewardedCosmetics.inventoryKey)
            let restored = AtelierRewardedCosmetics(defaults: storage, mode: .disabled)
            XCTAssertFalse(restored.roseTrailUnlocked)
            XCTAssertFalse(restored.useRoseTrail)
            XCTAssertEqual(restored.phase, .idle)
            XCTAssertNil(restored.attemptToken)
        }
    }

    func testUnownedInventoryCannotActivateThePalette() throws {
        let inconsistent = try JSONSerialization.data(withJSONObject: [
            "version": 1, "roseTrailUnlocked": false, "useRoseTrail": true,
        ])
        storage.set(inconsistent, forKey: AtelierRewardedCosmetics.inventoryKey)
        let restored = AtelierRewardedCosmetics(defaults: storage, mode: .disabled)
        XCTAssertFalse(restored.roseTrailUnlocked)
        XCTAssertFalse(restored.useRoseTrail)
        restored.toggleRoseTrail(true)
        XCTAssertFalse(restored.roseTrailUnlocked)
        XCTAssertFalse(restored.useRoseTrail)
    }

    #if DEBUG
    private func mockController(denied: Bool = false, offline: Bool = false,
                                activateScene: Bool = true)
        -> (AtelierRewardedCosmetics, RecordingRewardedProvider) {
        let provider = RecordingRewardedProvider()
        let controller = AtelierRewardedCosmetics(defaults: storage,
            mode: .localMock(denied: denied, offline: offline), provider: provider)
        if activateScene { controller.sceneActivityChanged(true) }
        return (controller, provider)
    }

    private func start(_ controller: AtelierRewardedCosmetics,
                       provider: RecordingRewardedProvider,
                       through phase: RewardedCosmeticPhase = .presenting) throws -> UUID {
        let previousLoads = provider.loadTokens.count
        let previousPresentations = provider.presentationTokens.count
        XCTAssertTrue(controller.beginOptionalPreview())
        let token = try XCTUnwrap(controller.attemptToken)
        XCTAssertEqual(controller.phase, .loading)
        XCTAssertEqual(provider.loadTokens.count, previousLoads + 1)
        XCTAssertEqual(provider.loadTokens.last, token)
        XCTAssertTrue(controller.previewPresented)
        if phase == .ready || phase == .presenting {
            provider.send(.loaded(token: token))
            XCTAssertEqual(controller.phase, .ready)
            XCTAssertEqual(provider.presentationTokens.count, previousPresentations + 1)
            XCTAssertEqual(provider.presentationTokens.last, token)
        }
        if phase == .presenting { provider.send(.presented(token: token)) }
        XCTAssertEqual(controller.phase, phase)
        assertNoUnlock(controller)
        return token
    }

    private func earn(_ controller: AtelierRewardedCosmetics,
                      provider: RecordingRewardedProvider) throws -> UUID {
        let token = try start(controller, provider: provider)
        provider.send(.earned(token: token))
        XCTAssertEqual(controller.phase, .earned)
        XCTAssertTrue(controller.roseTrailUnlocked)
        XCTAssertTrue(controller.useRoseTrail)
        XCTAssertEqual(controller.grantedReward, .roseTrail)
        let saved = try persistedInventory()
        XCTAssertEqual(saved["version"] as? Int, 1)
        XCTAssertEqual(saved["roseTrailUnlocked"] as? Bool, true)
        XCTAssertEqual(saved["useRoseTrail"] as? Bool, true)
        return token
    }

    private func assertEarnedSurvivesClosure(_ controller: AtelierRewardedCosmetics,
                                             provider: RecordingRewardedProvider,
                                             token: UUID) throws {
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.attemptToken)
        XCTAssertFalse(controller.previewPresented)
        XCTAssertTrue(controller.roseTrailUnlocked)
        XCTAssertEqual(controller.grantedReward, .roseTrail)
        provider.send(.earned(token: token))
        provider.send(.failed(token: token))
        XCTAssertTrue(controller.roseTrailUnlocked)
        let freshStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let restored = AtelierRewardedCosmetics(defaults: freshStorage, mode: .disabled)
        XCTAssertTrue(restored.roseTrailUnlocked)
        XCTAssertEqual(restored.useRoseTrail, controller.useRoseTrail)
        XCTAssertFalse(restored.previewPresented)
        XCTAssertNil(restored.attemptToken)
    }

    func testEarnedPersistsOnceWithoutReenablingAUserDisabledPaletteOrOfferingAgain() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        controller.toggleRoseTrail(false)
        let savedAfterUserChoice = storage.data(forKey: AtelierRewardedCosmetics.inventoryKey)
        for _ in 0..<5 { provider.send(.earned(token: token)) }
        XCTAssertTrue(controller.roseTrailUnlocked)
        XCTAssertFalse(controller.useRoseTrail, "Duplicate earned callbacks must not overwrite a later user choice.")
        XCTAssertEqual(storage.data(forKey: AtelierRewardedCosmetics.inventoryKey), savedAfterUserChoice)
        XCTAssertFalse(controller.beginOptionalPreview())
        XCTAssertEqual(controller.phase, .earned)
        XCTAssertEqual(controller.attemptToken, token)
        XCTAssertTrue(controller.previewPresented)
        XCTAssertTrue(provider.cancellationTokens.isEmpty)
        XCTAssertEqual(provider.loadTokens, [token])
        XCTAssertEqual(provider.presentationTokens, [token])
        provider.send(.dismissed(token: token))
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.attemptToken)
        XCTAssertFalse(controller.previewPresented)
        XCTAssertEqual(provider.cancellationTokens, [token])
        XCTAssertFalse(controller.beginOptionalPreview())
        XCTAssertEqual(provider.cancellationTokens, [token])
        XCTAssertEqual(provider.loadTokens, [token])
        XCTAssertEqual(provider.presentationTokens, [token])
        let (restored, restoredProvider) = mockController()
        XCTAssertTrue(restored.roseTrailUnlocked)
        XCTAssertFalse(restored.useRoseTrail)
        XCTAssertFalse(restored.canBeginOptionalPreview)
        XCTAssertFalse(restored.beginOptionalPreview())
        XCTAssertTrue(restoredProvider.loadTokens.isEmpty)
    }

    func testClickWhilePresentingNeverUnlocksOrWritesInventory() throws {
        let (controller, provider) = mockController()
        let token = try start(controller, provider: provider)
        provider.send(.clicked(token: token))
        provider.send(.clicked(token: token))
        XCTAssertEqual(controller.phase, .presenting)
        XCTAssertEqual(controller.attemptToken, token)
        XCTAssertTrue(controller.previewPresented)
        assertNoUnlock(controller)
    }

    func testDismissWithoutEarnedNeverCreatesADurableUnlock() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            let (controller, provider) = mockController()
            let token = try start(controller, provider: provider, through: phase)
            provider.send(.dismissed(token: token))
            XCTAssertEqual(controller.phase, .idle)
            XCTAssertNil(controller.attemptToken)
            XCTAssertFalse(controller.previewPresented)
            provider.send(.earned(token: token))
            assertNoUnlock(controller)
        }
    }

    func testFailureWithoutEarnedNeverCreatesADurableUnlock() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            let (controller, provider) = mockController()
            let token = try start(controller, provider: provider, through: phase)
            provider.send(.failed(token: token))
            XCTAssertEqual(controller.phase, .idle)
            XCTAssertNil(controller.attemptToken)
            XCTAssertFalse(controller.previewPresented)
            provider.send(.earned(token: token))
            assertNoUnlock(controller)
        }
    }

    func testCancellationWithoutEarnedNeverCreatesADurableUnlock() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            let (controller, provider) = mockController()
            let token = try start(controller, provider: provider, through: phase)
            controller.cancelPendingOffer()
            controller.cancelPendingOffer()
            XCTAssertEqual(controller.phase, .idle)
            XCTAssertNil(controller.attemptToken)
            XCTAssertFalse(controller.previewPresented)
            XCTAssertEqual(provider.cancellationTokens, [token])
            provider.send(.earned(token: token))
            assertNoUnlock(controller)
        }
    }

    func testPrematureAndWrongTokenEarnedCallbacksCannotUnlock() throws {
        let (controller, provider) = mockController()
        let token = try start(controller, provider: provider, through: .loading)
        provider.send(.earned(token: token))
        assertNoUnlock(controller)
        provider.send(.loaded(token: token))
        provider.send(.earned(token: token))
        XCTAssertEqual(controller.phase, .ready)
        assertNoUnlock(controller)
        provider.send(.presented(token: token))
        provider.send(.earned(token: UUID()))
        XCTAssertEqual(controller.phase, .presenting)
        assertNoUnlock(controller)
    }

    func testStaleCallbacksCannotCancelOrRewardANewAttempt() throws {
        let (controller, provider) = mockController()
        let first = try start(controller, provider: provider)
        controller.cancelPendingOffer()
        let second = try start(controller, provider: provider, through: .loading)
        XCTAssertNotEqual(first, second)
        for event in [AtelierRewardedProviderEvent.loaded(token: first),
                      .presented(token: first), .earned(token: first),
                      .clicked(token: first), .dismissed(token: first), .failed(token: first)] {
            provider.send(event)
            XCTAssertEqual(controller.phase, .loading)
            XCTAssertEqual(controller.attemptToken, second)
            assertNoUnlock(controller)
        }
        XCTAssertEqual(provider.loadTokens, [first, second])
        XCTAssertEqual(provider.presentationTokens, [first])
        XCTAssertEqual(provider.cancellationTokens, [first])
        provider.send(.loaded(token: second))
        provider.send(.presented(token: second))
        provider.send(.earned(token: second))
        XCTAssertTrue(controller.roseTrailUnlocked)
    }

    func testBackgroundCancelsAndForegroundNeedsANewExplicitOffer() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            let (controller, provider) = mockController()
            let first = try start(controller, provider: provider, through: phase)
            controller.sceneActivityChanged(false)
            XCTAssertEqual(controller.phase, .idle)
            XCTAssertNil(controller.attemptToken)
            XCTAssertFalse(controller.previewPresented)
            XCTAssertEqual(provider.cancellationTokens, [first])
            provider.send(.presented(token: first))
            provider.send(.earned(token: first))
            assertNoUnlock(controller)
            controller.sceneActivityChanged(true)
            XCTAssertEqual(controller.phase, .idle)
            XCTAssertNil(controller.attemptToken)
            XCTAssertEqual(provider.loadTokens, [first])
            let second = try start(controller, provider: provider, through: .loading)
            XCTAssertNotEqual(first, second)
            controller.cancelPendingOffer()
        }
    }

    func testConsentWithdrawalCancelsAndRejectsLateEarnedCallbacks() throws {
        let (controller, provider) = mockController()
        let token = try start(controller, provider: provider)
        controller.withdrawLocalPreviewConsent()
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.attemptToken)
        XCTAssertFalse(controller.previewPresented)
        XCTAssertEqual(provider.cancellationTokens, [token])
        provider.send(.earned(token: token))
        controller.sceneActivityChanged(false)
        controller.sceneActivityChanged(true)
        XCTAssertFalse(controller.canBeginOptionalPreview)
        XCTAssertFalse(controller.beginOptionalPreview())
        XCTAssertEqual(provider.loadTokens, [token])
        assertNoUnlock(controller)
    }

    func testSynchronousEarnedCallbackDuringProviderCancellationCannotUnlock() throws {
        let cancellations: [@MainActor (AtelierRewardedCosmetics) -> Void] = [
            { $0.cancelPendingOffer() },
            { $0.sceneActivityChanged(false) },
            { $0.withdrawLocalPreviewConsent() },
        ]
        for cancel in cancellations {
            let (controller, provider) = mockController()
            let token = try start(controller, provider: provider)
            provider.emitsEarnedSynchronouslyWhenCancelled = true
            cancel(controller)
            XCTAssertEqual(provider.cancellationTokens, [token])
            XCTAssertEqual(controller.phase, .idle)
            XCTAssertNil(controller.attemptToken)
            assertNoUnlock(controller)
        }
    }

    func testEarnedUnlockSurvivesDismissal() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        provider.send(.dismissed(token: token))
        try assertEarnedSurvivesClosure(controller, provider: provider, token: token)
    }

    func testEarnedUnlockSurvivesLaterFailure() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        provider.send(.failed(token: token))
        try assertEarnedSurvivesClosure(controller, provider: provider, token: token)
    }

    func testEarnedUnlockSurvivesCancellation() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        controller.cancelPendingOffer()
        try assertEarnedSurvivesClosure(controller, provider: provider, token: token)
    }

    func testEarnedUnlockSurvivesBackgrounding() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        controller.sceneActivityChanged(false)
        try assertEarnedSurvivesClosure(controller, provider: provider, token: token)
    }

    func testEarnedUnlockSurvivesConsentWithdrawal() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        controller.withdrawLocalPreviewConsent()
        try assertEarnedSurvivesClosure(controller, provider: provider, token: token)
    }

    func testRelaunchRestoresPermanentUnlockAndBothPalettePreferences() throws {
        let (controller, provider) = mockController()
        let token = try earn(controller, provider: provider)
        provider.send(.dismissed(token: token))
        let freshStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let restoredOn = AtelierRewardedCosmetics(defaults: freshStorage, mode: .disabled)
        XCTAssertTrue(restoredOn.roseTrailUnlocked)
        XCTAssertTrue(restoredOn.useRoseTrail)
        XCTAssertFalse(restoredOn.previewPresented)
        XCTAssertNil(restoredOn.attemptToken)
        restoredOn.toggleRoseTrail(false)
        let anotherStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let restoredOff = AtelierRewardedCosmetics(defaults: anotherStorage, mode: .disabled)
        XCTAssertTrue(restoredOff.roseTrailUnlocked)
        XCTAssertFalse(restoredOff.useRoseTrail)
        restoredOff.toggleRoseTrail(true)
        let restoredAgain = AtelierRewardedCosmetics(defaults: storage, mode: .disabled)
        XCTAssertTrue(restoredAgain.roseTrailUnlocked)
        XCTAssertTrue(restoredAgain.useRoseTrail)
        XCTAssertEqual(provider.loadTokens, [token])
    }

    func testDeniedMockPermissionNeverRequestsOrUnlocks() {
        let (controller, provider) = mockController(denied: true)
        XCTAssertTrue(controller.isLocalPreviewEnabled)
        XCTAssertFalse(controller.canBeginOptionalPreview)
        XCTAssertFalse(controller.beginOptionalPreview())
        let token = UUID()
        provider.send(.loaded(token: token))
        provider.send(.presented(token: token))
        provider.send(.earned(token: token))
        XCTAssertTrue(provider.loadTokens.isEmpty)
        XCTAssertTrue(provider.presentationTokens.isEmpty)
        XCTAssertFalse(controller.previewPresented)
        assertNoUnlock(controller)
    }

    func testOfflineMockAvailabilityNeverRequestsOrUnlocks() {
        let (controller, provider) = mockController(offline: true)
        XCTAssertTrue(controller.isLocalPreviewEnabled)
        XCTAssertFalse(controller.canBeginOptionalPreview)
        XCTAssertFalse(controller.beginOptionalPreview())
        let token = UUID()
        provider.send(.loaded(token: token))
        provider.send(.presented(token: token))
        provider.send(.earned(token: token))
        XCTAssertTrue(provider.loadTokens.isEmpty)
        XCTAssertTrue(provider.presentationTokens.isEmpty)
        XCTAssertFalse(controller.previewPresented)
        assertNoUnlock(controller)
    }

    func testInactiveSceneBlocksAnOtherwisePermittedMockOffer() {
        let (controller, provider) = mockController(activateScene: false)
        XCTAssertFalse(controller.beginOptionalPreview())
        XCTAssertTrue(provider.loadTokens.isEmpty)
        XCTAssertFalse(controller.previewPresented)
        assertNoUnlock(controller)
        controller.sceneActivityChanged(true)
        XCTAssertTrue(controller.beginOptionalPreview())
        XCTAssertEqual(provider.loadTokens.count, 1)
        controller.cancelPendingOffer()
    }

    func testGoingOfflineCancelsAndReturningOnlineDoesNotResumeAnOldAttempt() throws {
        let (controller, provider) = mockController()
        let token = try start(controller, provider: provider)
        controller.setLocalPreviewAvailability(.offline)
        XCTAssertEqual(controller.phase, .idle)
        XCTAssertNil(controller.attemptToken)
        XCTAssertFalse(controller.previewPresented)
        XCTAssertEqual(provider.cancellationTokens, [token])
        provider.send(.earned(token: token))
        XCTAssertFalse(controller.beginOptionalPreview())
        assertNoUnlock(controller)
        controller.setLocalPreviewAvailability(.available)
        XCTAssertNil(controller.attemptToken)
        XCTAssertEqual(provider.loadTokens, [token])
        XCTAssertTrue(controller.canBeginOptionalPreview)
    }

    func testShippedLocalMockAllowsExplicitStaleCallbacksWithoutUnlockingWrongAttempt() throws {
        let provider = AtelierMockRewardedProvider()
        let controller = AtelierRewardedCosmetics(defaults: storage, mode: .localMock(), provider: provider)
        controller.sceneActivityChanged(true)
        XCTAssertTrue(controller.beginOptionalPreview())
        let first = try XCTUnwrap(controller.attemptToken)
        XCTAssertEqual(controller.phase, .presenting)
        XCTAssertEqual(provider.loadCount, 1)
        XCTAssertEqual(provider.presentationCount, 1)
        provider.simulateClick(token: first)
        assertNoUnlock(controller)
        controller.cancelPendingOffer()
        XCTAssertTrue(controller.beginOptionalPreview())
        let second = try XCTUnwrap(controller.attemptToken)
        XCTAssertNotEqual(first, second)
        provider.simulateLoaded(token: first)
        provider.simulatePresented(token: first)
        provider.simulateEarned(token: first)
        provider.simulateDismissed(token: first)
        provider.simulateFailure(token: first)
        provider.simulateClick(token: first)
        XCTAssertEqual(controller.phase, .presenting)
        XCTAssertEqual(controller.attemptToken, second)
        XCTAssertEqual(provider.loadCount, 2)
        XCTAssertEqual(provider.presentationCount, 2)
        assertNoUnlock(controller)
        provider.simulateEarned(token: second)
        XCTAssertTrue(controller.roseTrailUnlocked)
        provider.simulateDismissed(token: second)
        XCTAssertTrue(controller.roseTrailUnlocked)
        XCTAssertFalse(controller.previewPresented)
        XCTAssertNil(controller.attemptToken)
        XCTAssertEqual(try persistedInventory()["roseTrailUnlocked"] as? Bool, true)
    }

    func testStaleModalCancellationCannotCloseANewAttempt() throws {
        let (controller, provider) = mockController()
        let first = try start(controller, provider: provider)
        XCTAssertTrue(controller.cancelPendingOffer(token: first))
        let second = try start(controller, provider: provider)
        XCTAssertNotEqual(first, second)
        // An old sheet can report both disappearance and dismissal after retry.
        XCTAssertFalse(controller.cancelPendingOffer(token: first))
        XCTAssertFalse(controller.cancelPendingOffer(token: first))
        XCTAssertEqual(controller.attemptToken, second)
        XCTAssertEqual(controller.phase, .presenting)
        XCTAssertTrue(controller.previewPresented)
        XCTAssertEqual(provider.cancellationTokens, [first])
        assertNoUnlock(controller)
        XCTAssertTrue(controller.cancelPendingOffer(token: second))
        XCTAssertEqual(provider.cancellationTokens, [first, second])
        XCTAssertNil(controller.attemptToken)
        XCTAssertFalse(controller.previewPresented)
        assertNoUnlock(controller)
    }

    func testStaleModalCompletionCannotEarnANewLocalPreview() throws {
        let provider = AtelierMockRewardedProvider()
        let controller = AtelierRewardedCosmetics(defaults: storage, mode: .localMock(), provider: provider)
        controller.sceneActivityChanged(true)
        XCTAssertTrue(controller.beginOptionalPreview())
        let first = try XCTUnwrap(controller.attemptToken)
        XCTAssertTrue(controller.cancelPendingOffer(token: first))
        XCTAssertTrue(controller.beginOptionalPreview())
        let second = try XCTUnwrap(controller.attemptToken)
        XCTAssertNotEqual(first, second)
        controller.completeLocalPreview(token: first)
        XCTAssertEqual(controller.attemptToken, second)
        XCTAssertEqual(controller.phase, .presenting)
        XCTAssertTrue(controller.previewPresented)
        XCTAssertEqual(provider.cancelCount, 1)
        assertNoUnlock(controller)
        controller.completeLocalPreview(token: second)
        XCTAssertTrue(controller.roseTrailUnlocked)
        XCTAssertEqual(controller.grantedReward, .roseTrail)
        XCTAssertEqual(controller.phase, .earned)
    }
    #endif
}
