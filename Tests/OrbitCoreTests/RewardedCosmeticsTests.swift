import Foundation
import XCTest
@testable import OrbitCore

final class RewardedCosmeticsTests: XCTestCase {
    private var permittedMockGate: RewardedGate {
        RewardedGate(enabled: true, consentRefreshedThisLaunch: true, canRequestAds: true,
                     audienceVerified: true, sceneActive: true, availability: .available)
    }

    private var closedGateFixtures: [(String, RewardedGate)] {
        let changes: [(String, (inout RewardedGate) -> Void)] = [
            ("disabled", { $0.enabled = false }),
            ("consent not refreshed this launch", { $0.consentRefreshedThisLaunch = false }),
            ("ads not permitted", { $0.canRequestAds = false }),
            ("audience not verified", { $0.audienceVerified = false }),
            ("inactive scene", { $0.sceneActive = false }),
            ("unknown availability", { $0.availability = .unknown }),
            ("offline", { $0.availability = .offline }),
            ("unavailable", { $0.availability = .unavailable }),
        ]
        return changes.map { name, change in
            var gate = permittedMockGate
            change(&gate)
            return (name, gate)
        }
    }

    private func prepared(_ phase: RewardedCosmeticPhase) throws -> (RewardedCosmeticFlow, UUID) {
        var flow = RewardedCosmeticFlow()
        let token = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        if phase == .ready || phase == .presenting || phase == .earned {
            XCTAssertTrue(flow.loadSucceeded(token: token))
        }
        if phase == .presenting || phase == .earned {
            XCTAssertTrue(flow.present(token: token))
        }
        if phase == .earned { XCTAssertEqual(flow.earned(token: token), .roseTrail) }
        XCTAssertEqual(flow.phase, phase)
        return (flow, token)
    }

    func testProductionDefaultsDisableRequests() {
        XCTAssertFalse(RewardedGate.productionAdsEnabled)
        let gate = RewardedGate()
        XCTAssertFalse(gate.enabled)
        XCTAssertFalse(gate.consentRefreshedThisLaunch)
        XCTAssertFalse(gate.canRequestAds)
        XCTAssertFalse(gate.audienceVerified)
        XCTAssertFalse(gate.sceneActive)
        XCTAssertEqual(gate.availability, .unknown)
        XCTAssertFalse(gate.permitsRequest)
        var flow = RewardedCosmeticFlow()
        XCTAssertNil(flow.begin(gate: gate, alreadyUnlocked: false))
        XCTAssertEqual(flow.phase, .idle)
        XCTAssertNil(flow.attemptToken)
    }

    func testEveryClosedGateBlocksRequestsWithoutAReward() {
        for (name, gate) in closedGateFixtures {
            var flow = RewardedCosmeticFlow()
            XCTAssertFalse(gate.permitsRequest, name)
            XCTAssertNil(flow.begin(gate: gate, alreadyUnlocked: false), name)
            XCTAssertEqual(flow.phase, .idle, name)
            XCTAssertNil(flow.attemptToken, name)
            XCTAssertNil(flow.grantedReward, name)
        }
    }

    func testUnknownAndDeclinedMockPermissionCannotRequestAds() {
        var unknown = permittedMockGate
        unknown.consentRefreshedThisLaunch = false
        unknown.canRequestAds = false
        var declined = permittedMockGate
        declined.canRequestAds = false
        for gate in [unknown, declined] {
            var flow = RewardedCosmeticFlow()
            XCTAssertNil(flow.begin(gate: gate, alreadyUnlocked: false))
            XCTAssertFalse(flow.rewardWasEarned)
        }
    }

    func testBeginLoadAndPresentDoNotGrantAReward() throws {
        var flow = RewardedCosmeticFlow()
        let token = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        XCTAssertEqual(flow.phase, .loading)
        XCTAssertNil(flow.grantedReward)
        XCTAssertTrue(flow.loadSucceeded(token: token))
        XCTAssertEqual(flow.phase, .ready)
        XCTAssertNil(flow.grantedReward)
        XCTAssertTrue(flow.present(token: token))
        XCTAssertEqual(flow.phase, .presenting)
        XCTAssertFalse(flow.rewardWasEarned)
        XCTAssertNil(flow.grantedReward)
    }

    func testRewardIsGrantedExactlyOnceOnlyDuringMatchingPresentation() throws {
        var flow = RewardedCosmeticFlow()
        let token = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        XCTAssertNil(flow.earned(token: token))
        XCTAssertTrue(flow.loadSucceeded(token: token))
        XCTAssertNil(flow.earned(token: token))
        XCTAssertTrue(flow.present(token: token))
        XCTAssertNil(flow.earned(token: UUID()))
        XCTAssertEqual(flow.earned(token: token), .roseTrail)
        XCTAssertEqual(flow.phase, .earned)
        XCTAssertEqual(flow.grantedReward, .roseTrail)
        XCTAssertTrue(flow.rewardWasEarned)
        for _ in 0..<10 { XCTAssertNil(flow.earned(token: token)) }
    }

    func testDismissBeforeEarnedNeverGrantsAReward() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            var (flow, token) = try prepared(phase)
            XCTAssertTrue(flow.dismiss(token: token))
            XCTAssertEqual(flow.phase, .idle)
            XCTAssertNil(flow.attemptToken)
            XCTAssertNil(flow.grantedReward)
            XCTAssertNil(flow.earned(token: token))
            XCTAssertFalse(flow.dismiss(token: token))
        }
    }

    func testFailureBeforeEarnedNeverGrantsAReward() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            var (flow, token) = try prepared(phase)
            XCTAssertTrue(flow.fail(token: token))
            XCTAssertEqual(flow.phase, .idle)
            XCTAssertNil(flow.attemptToken)
            XCTAssertNil(flow.grantedReward)
            XCTAssertNil(flow.earned(token: token))
            XCTAssertFalse(flow.fail(token: token))
        }
    }

    func testCancellationBeforeEarnedNeverGrantsAReward() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            var (flow, token) = try prepared(phase)
            XCTAssertTrue(flow.cancel(token: token))
            XCTAssertEqual(flow.phase, .idle)
            XCTAssertNil(flow.attemptToken)
            XCTAssertNil(flow.grantedReward)
            XCTAssertNil(flow.earned(token: token))
            XCTAssertFalse(flow.cancel(token: token))
            var (ownerCancelled, ownerToken) = try prepared(phase)
            XCTAssertTrue(ownerCancelled.cancel())
            XCTAssertFalse(ownerCancelled.cancel())
            XCTAssertNil(ownerCancelled.attemptToken)
            XCTAssertNil(ownerCancelled.earned(token: ownerToken))
            XCTAssertNil(ownerCancelled.grantedReward)
        }
    }

    func testRetryUsesFreshTokenAndIgnoresEveryStaleCallback() throws {
        var (flow, first) = try prepared(.presenting)
        XCTAssertTrue(flow.fail(token: first))
        let second = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(flow.loadSucceeded(token: first))
        XCTAssertFalse(flow.present(token: first))
        XCTAssertNil(flow.earned(token: first))
        XCTAssertFalse(flow.dismiss(token: first))
        XCTAssertFalse(flow.fail(token: first))
        XCTAssertFalse(flow.cancel(token: first))
        XCTAssertEqual(flow.attemptToken, second)
        XCTAssertEqual(flow.phase, .loading)
        XCTAssertTrue(flow.loadSucceeded(token: second))
        XCTAssertTrue(flow.present(token: second))
        XCTAssertNil(flow.earned(token: first))
        XCTAssertEqual(flow.earned(token: second), .roseTrail)
    }

    func testDuplicateBeginDoesNotReplaceAnEligibleActiveAttempt() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            var (flow, token) = try prepared(phase)
            XCTAssertNil(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
            XCTAssertEqual(flow.attemptToken, token)
            XCTAssertEqual(flow.phase, phase)
            XCTAssertNil(flow.grantedReward)
        }
    }

    func testBackgroundInvalidatesLoadingReadyAndPresentingAttempts() throws {
        for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
            var (flow, token) = try prepared(phase)
            var background = permittedMockGate
            background.sceneActive = false
            XCTAssertTrue(flow.gateChanged(background))
            XCTAssertEqual(flow.phase, .idle)
            XCTAssertNil(flow.attemptToken)
            XCTAssertFalse(flow.loadSucceeded(token: token))
            XCTAssertFalse(flow.present(token: token))
            XCTAssertNil(flow.earned(token: token))
            XCTAssertNil(flow.grantedReward)
        }
    }

    func testConsentWithdrawalAndRefreshInvalidationCancelAnAttempt() throws {
        var withdrawn = permittedMockGate
        withdrawn.canRequestAds = false
        var notRefreshed = permittedMockGate
        notRefreshed.consentRefreshedThisLaunch = false
        for gate in [withdrawn, notRefreshed] {
            for phase in [RewardedCosmeticPhase.loading, .ready, .presenting] {
                var (flow, token) = try prepared(phase)
                XCTAssertTrue(flow.gateChanged(gate))
                XCTAssertNil(flow.attemptToken)
                XCTAssertNil(flow.earned(token: token))
                XCTAssertNil(flow.grantedReward)
                XCTAssertNil(flow.begin(gate: gate, alreadyUnlocked: false))
            }
        }
    }

    func testEveryClosedGateInvalidatesAPresentingAttempt() throws {
        for (name, gate) in closedGateFixtures {
            var (flow, token) = try prepared(.presenting)
            XCTAssertTrue(flow.gateChanged(gate), name)
            XCTAssertEqual(flow.phase, .idle, name)
            XCTAssertNil(flow.attemptToken, name)
            XCTAssertNil(flow.earned(token: token), name)
            XCTAssertNil(flow.grantedReward, name)
        }
    }

    func testEarnedGrantSurvivesDismissFailureCancellationAndGateClosure() throws {
        let closingEvents: [(inout RewardedCosmeticFlow, UUID) -> Bool] = [
            { $0.dismiss(token: $1) },
            { $0.fail(token: $1) },
            { $0.cancel(token: $1) },
            { flow, _ in flow.cancel() },
            { flow, _ in flow.gateChanged(RewardedGate()) },
        ]
        for close in closingEvents {
            var (flow, token) = try prepared(.earned)
            XCTAssertTrue(close(&flow, token))
            XCTAssertEqual(flow.phase, .idle)
            XCTAssertNil(flow.attemptToken)
            XCTAssertEqual(flow.grantedReward, .roseTrail)
            XCTAssertTrue(flow.rewardWasEarned)
            XCTAssertNil(flow.earned(token: token))
            XCTAssertNil(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        }
    }

    func testAlreadyUnlockedCosmeticCannotStartOrGrantAgain() throws {
        var flow = RewardedCosmeticFlow()
        XCTAssertNil(flow.begin(gate: permittedMockGate, alreadyUnlocked: true))
        XCTAssertEqual(flow.phase, .idle)
        XCTAssertNil(flow.attemptToken)
        // An inventory update reported while an attempt is pending also closes it.
        let token = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        XCTAssertTrue(flow.loadSucceeded(token: token))
        XCTAssertTrue(flow.present(token: token))
        XCTAssertNil(flow.begin(gate: permittedMockGate, alreadyUnlocked: true))
        XCTAssertNil(flow.attemptToken)
        XCTAssertNil(flow.earned(token: token))
        XCTAssertNil(flow.grantedReward)
    }

    func testReopeningAGateDoesNotReviveAnInvalidatedAttempt() throws {
        var (flow, first) = try prepared(.presenting)
        XCTAssertTrue(flow.gateChanged(RewardedGate()))
        XCTAssertFalse(flow.gateChanged(permittedMockGate))
        XCTAssertEqual(flow.phase, .idle)
        XCTAssertNil(flow.attemptToken)
        XCTAssertNil(flow.earned(token: first))
        let second = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(flow.phase, .loading)
    }

    func testIllegalOrRepeatedCallbacksDoNotAdvanceFlow() throws {
        var flow = RewardedCosmeticFlow()
        let token = try XCTUnwrap(flow.begin(gate: permittedMockGate, alreadyUnlocked: false))
        XCTAssertFalse(flow.present(token: token))
        XCTAssertNil(flow.earned(token: token))
        XCTAssertEqual(flow.phase, .loading)
        XCTAssertTrue(flow.loadSucceeded(token: token))
        XCTAssertFalse(flow.loadSucceeded(token: token))
        XCTAssertNil(flow.earned(token: token))
        XCTAssertTrue(flow.present(token: token))
        XCTAssertFalse(flow.present(token: token))
        XCTAssertFalse(flow.loadSucceeded(token: token))
        XCTAssertEqual(flow.phase, .presenting)
        XCTAssertNil(flow.grantedReward)
    }

    func testEquivalentOpenGateDoesNotInvalidateActiveAttempt() throws {
        var (flow, token) = try prepared(.presenting)
        XCTAssertFalse(flow.gateChanged(permittedMockGate))
        XCTAssertEqual(flow.phase, .presenting)
        XCTAssertEqual(flow.attemptToken, token)
        XCTAssertEqual(flow.earned(token: token), .roseTrail)
    }

    func testIdleFlowRejectsUnsolicitedCallbacks() {
        var flow = RewardedCosmeticFlow()
        let token = UUID()
        XCTAssertFalse(flow.loadSucceeded(token: token))
        XCTAssertFalse(flow.present(token: token))
        XCTAssertNil(flow.earned(token: token))
        XCTAssertFalse(flow.dismiss(token: token))
        XCTAssertFalse(flow.fail(token: token))
        XCTAssertFalse(flow.cancel(token: token))
        XCTAssertFalse(flow.cancel())
        XCTAssertEqual(flow.phase, .idle)
        XCTAssertNil(flow.attemptToken)
        XCTAssertNil(flow.grantedReward)
    }
}
