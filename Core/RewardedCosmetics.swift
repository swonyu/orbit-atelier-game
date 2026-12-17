import Foundation

/// A permanent visual choice. It never changes physics, stages, sparks, medals,
/// retries, route guidance, or any other gameplay capability.
public enum CosmeticReward: String, Codable, CaseIterable, Hashable, Sendable {
    case roseTrail
}

/// Availability supplied by the caller. In this prototype it is only a local
/// mock fixture; no network availability or ad inventory is queried.
public enum RewardedAvailability: String, Codable, Equatable, Sendable {
    case unknown
    case available
    case offline
    case unavailable
}

/// All conditions must be positively established before a mock attempt starts.
///
/// These fields are NOT a consent SDK and do not establish real UMP consent.
/// The current app has no production ad SDK or consent integration. Mock values
/// must stay in the Debug-only local demonstration; production remains disabled.
public struct RewardedGate: Equatable, Sendable {
    public static let productionAdsEnabled = false

    public var enabled: Bool
    public var consentRefreshedThisLaunch: Bool
    public var canRequestAds: Bool
    public var audienceVerified: Bool
    public var sceneActive: Bool
    public var availability: RewardedAvailability

    public init(
        enabled: Bool = RewardedGate.productionAdsEnabled,
        consentRefreshedThisLaunch: Bool = false,
        canRequestAds: Bool = false,
        audienceVerified: Bool = false,
        sceneActive: Bool = false,
        availability: RewardedAvailability = .unknown
    ) {
        self.enabled = enabled
        self.consentRefreshedThisLaunch = consentRefreshedThisLaunch
        self.canRequestAds = canRequestAds
        self.audienceVerified = audienceVerified
        self.sceneActive = sceneActive
        self.availability = availability
    }

    public var permitsRequest: Bool {
        enabled && consentRefreshedThisLaunch && canRequestAds &&
            audienceVerified && sceneActive && availability == .available
    }
}

public enum RewardedCosmeticPhase: String, Equatable, Sendable {
    case idle
    case loading
    case ready
    case presenting
    /// The earned callback was accepted; the provider may still be closing.
    case earned
}

/// A value state machine for one optional cosmetic reward.
///
/// Own and mutate one instance on a serialized owner, such as the app's existing
/// MainActor model. A copied value is an independent machine, not a global
/// entitlement ledger. The caller persists an accepted reward in its separate
/// cosmetic inventory and passes that inventory's value to `begin`.
///
/// Every provider callback must carry the UUID returned by `begin`. Closing a
/// gate or cancelling invalidates that UUID. Reopening a gate never resumes an
/// old attempt. An accepted earned reward survives all later closing events.
public struct RewardedCosmeticFlow: Sendable {
    public private(set) var phase: RewardedCosmeticPhase = .idle
    public private(set) var attemptToken: UUID?
    public private(set) var grantedReward: CosmeticReward?

    /// True once this machine accepted an earned callback, including after close.
    public var rewardWasEarned: Bool { grantedReward != nil }

    private var currentGate = RewardedGate()

    public init() {}

    /// Starts only from idle with every gate open and an unowned cosmetic.
    /// A duplicate eligible request leaves its existing attempt untouched.
    /// A closed gate or a reported existing unlock cancels any pending attempt.
    public mutating func begin(gate: RewardedGate, alreadyUnlocked: Bool) -> UUID? {
        gateChanged(gate)
        guard !alreadyUnlocked else {
            invalidateAttempt()
            return nil
        }
        guard phase == .idle, grantedReward == nil, currentGate.permitsRequest else {
            return nil
        }
        let token = UUID()
        attemptToken = token
        phase = .loading
        return token
    }

    @discardableResult
    public mutating func loadSucceeded(token: UUID) -> Bool {
        guard accepts(token: token, phase: .loading) else { return false }
        phase = .ready
        return true
    }

    /// Presentation itself earns nothing. Call only when the provider presents.
    @discardableResult
    public mutating func present(token: UUID) -> Bool {
        guard accepts(token: token, phase: .ready) else { return false }
        phase = .presenting
        return true
    }

    /// The sole grant path: a matching earned callback during active presentation.
    /// The returned value must be applied to the separate local cosmetic inventory.
    /// Repeated, stale, premature, cancelled, or gate-blocked callbacks return nil.
    public mutating func earned(token: UUID) -> CosmeticReward? {
        guard accepts(token: token, phase: .presenting), grantedReward == nil else {
            return nil
        }
        grantedReward = .roseTrail
        phase = .earned
        return .roseTrail
    }

    /// Dismissal, including dismissal without an earned callback, grants nothing.
    @discardableResult
    public mutating func dismiss(token: UUID) -> Bool {
        close(token: token)
    }

    @discardableResult
    public mutating func fail(token: UUID) -> Bool {
        close(token: token)
    }

    /// Token-scoped cancellation is safe for delayed provider/UI callbacks.
    @discardableResult
    public mutating func cancel(token: UUID) -> Bool {
        close(token: token)
    }

    /// Owner-driven cancellation, for example when leaving the offer screen.
    @discardableResult
    public mutating func cancel() -> Bool {
        invalidateAttempt()
    }

    /// Call for every gate change, especially backgrounding or consent withdrawal.
    /// Returns true only when this change invalidates an active attempt.
    @discardableResult
    public mutating func gateChanged(_ gate: RewardedGate) -> Bool {
        currentGate = gate
        guard !gate.permitsRequest else { return false }
        return invalidateAttempt()
    }

    private func accepts(token: UUID, phase expectedPhase: RewardedCosmeticPhase) -> Bool {
        attemptToken == token && phase == expectedPhase && currentGate.permitsRequest
    }

    private mutating func close(token: UUID) -> Bool {
        guard attemptToken == token else { return false }
        return invalidateAttempt()
    }

    @discardableResult
    private mutating func invalidateAttempt() -> Bool {
        let hadAttempt = attemptToken != nil
        attemptToken = nil
        phase = .idle
        // Never clear grantedReward here: a later close cannot revoke an earn.
        return hadAttempt
    }
}
