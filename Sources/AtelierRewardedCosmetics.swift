import Foundation
import Observation
import SwiftUI

enum AtelierRewardedMode: Equatable, Sendable {
    case disabled
    case localMock(denied: Bool = false, offline: Bool = false)

    static func currentProcess() -> Self {
        #if DEBUG
        let arguments = Set(ProcessInfo.processInfo.arguments)
        guard arguments.contains("-ui-rewarded-mock") else { return .disabled }
        return .localMock(denied: arguments.contains("-ui-rewarded-denied"),
                          offline: arguments.contains("-ui-rewarded-offline"))
        #else
        return .disabled
        #endif
    }
}

enum AtelierRewardedProviderEvent: Sendable {
    case loaded(token: UUID)
    case presented(token: UUID)
    case earned(token: UUID)
    case dismissed(token: UUID)
    case failed(token: UUID)
    case clicked(token: UUID)

    var token: UUID {
        switch self {
        case .loaded(let token), .presented(let token), .earned(let token),
             .dismissed(let token), .failed(let token), .clicked(let token):
            return token
        }
    }
}

/// No production implementation exists. Every callback identifies its attempt.
@MainActor protocol AtelierRewardedProvider: AnyObject {
    var eventHandler: (@MainActor (AtelierRewardedProviderEvent) -> Void)? { get set }
    func load(token: UUID)
    func present(token: UUID)
    func cancel(token: UUID)
}

private struct AtelierCosmeticInventory: Codable {
    var version = 1
    var roseTrailUnlocked = false
    var useRoseTrail = false
}

@MainActor @Observable final class AtelierRewardedCosmetics {
    static let inventoryKey = "orbit.atelier.cosmetics.v1"

    private let defaults: UserDefaults
    private let mode: AtelierRewardedMode
    private let provider: (any AtelierRewardedProvider)?
    private var inventory = AtelierCosmeticInventory()
    private var flow = RewardedCosmeticFlow()
    private(set) var gate = RewardedGate()
    private(set) var previewPresented = false
    private(set) var localPreviewStatus = "No local preview has been started."
    private(set) var persistenceIssue = false

    var roseTrailUnlocked: Bool { inventory.roseTrailUnlocked }
    var useRoseTrail: Bool { inventory.roseTrailUnlocked && inventory.useRoseTrail }
    var phase: RewardedCosmeticPhase { flow.phase }
    var attemptToken: UUID? { flow.attemptToken }
    var grantedReward: CosmeticReward? { flow.grantedReward }

    var isLocalPreviewEnabled: Bool {
        #if DEBUG
        if case .localMock(_, _) = mode { return provider != nil }
        #endif
        return false
    }

    var canBeginOptionalPreview: Bool {
        isLocalPreviewEnabled && gate.permitsRequest && !roseTrailUnlocked &&
            flow.phase == .idle && flow.grantedReward == nil
    }

    var offerAvailabilityMessage: String {
        guard isLocalPreviewEnabled else { return "Local previews are disabled." }
        if roseTrailUnlocked { return "Rose comet trail is unlocked and saved on this device." }
        if !gate.canRequestAds || !gate.consentRefreshedThisLaunch {
            return "Local preview permission is denied or withdrawn. Nothing will load."
        }
        if gate.availability != .available {
            return "The local preview is unavailable in this test configuration."
        }
        if !gate.sceneActive { return "Return to the app to start a local preview." }
        return "This optional local preview unlocks a color choice only."
    }

    init(defaults: UserDefaults = .standard,
         mode: AtelierRewardedMode = .currentProcess(),
         provider: (any AtelierRewardedProvider)? = nil) {
        self.defaults = defaults
        #if DEBUG
        self.mode = mode
        switch mode {
        case .disabled:
            self.provider = nil
        case .localMock(let denied, let offline):
            self.provider = provider ?? AtelierMockRewardedProvider()
            // These are explicit LOCAL TEST FIXTURES. They do not refresh UMP
            // consent, establish an audience, or authorize production ads.
            gate = RewardedGate(enabled: true, consentRefreshedThisLaunch: true,
                                canRequestAds: !denied, audienceVerified: true,
                                sceneActive: false,
                                availability: offline ? .offline : .available)
        }
        if ProcessInfo.processInfo.arguments.contains("-ui-reset") {
            defaults.removeObject(forKey: Self.inventoryKey)
        }
        #else
        // Release ignores even injected mock modes/providers. There is no SDK,
        // network integration, ad identifier, or production offer path.
        self.mode = .disabled
        self.provider = nil
        #endif
        if let data = defaults.data(forKey: Self.inventoryKey),
           let saved = try? JSONDecoder().decode(AtelierCosmeticInventory.self, from: data),
           saved.version == 1 {
            inventory = saved
            if !inventory.roseTrailUnlocked { inventory.useRoseTrail = false }
        }
        self.provider?.eventHandler = { [weak self] event in
            self?.receiveProviderEvent(event)
        }
    }

    /// Called by the model's existing scene lifecycle. Reopening never resumes
    /// an old attempt, and closing a gate never revokes an earned cosmetic.
    func sceneActivityChanged(_ active: Bool) {
        gate.sceneActive = active
        applyGateChange()
        if !active { previewPresented = false }
    }

    @discardableResult
    func beginOptionalPreview() -> Bool {
        // Keep an earned preview attached to its token until its own dismissal.
        // A repeated offer must not invalidate that presentation or cancel it.
        guard isLocalPreviewEnabled, !roseTrailUnlocked, let provider,
              let token = flow.begin(gate: gate, alreadyUnlocked: roseTrailUnlocked) else {
            return false
        }
        previewPresented = true
        localPreviewStatus = "Preparing the local preview."
        provider.load(token: token)
        return true
    }

    func cancelPendingOffer() {
        guard let token = flow.attemptToken else {
            previewPresented = false
            return
        }
        cancelPendingOffer(token: token)
    }

    /// UI callbacks must carry the immutable token of their own presentation.
    /// An old sheet finishing dismissal cannot cancel a newer attempt.
    @discardableResult
    func cancelPendingOffer(token: UUID) -> Bool {
        guard flow.cancel(token: token) else { return false }
        // The token is already revoked before a provider can synchronously reply.
        previewPresented = false
        localPreviewStatus = roseTrailUnlocked
            ? "Your unlocked trail remains saved."
            : "Preview closed without unlocking a trail."
        provider?.cancel(token: token)
        return true
    }

    func toggleRoseTrail(_ enabled: Bool) {
        guard roseTrailUnlocked, inventory.useRoseTrail != enabled else { return }
        inventory.useRoseTrail = enabled
        persistInventory()
    }

    /// Withdraws only the local mock fixture, never a real consent SDK status.
    func withdrawLocalPreviewConsent() {
        gate.canRequestAds = false
        gate.consentRefreshedThisLaunch = false
        applyGateChange()
        previewPresented = false
        localPreviewStatus = "Local preview permission withdrawn. Earned choices stay saved."
    }

    /// Injectable provider boundary, also callable by tests with stale tokens.
    /// A click, load, presentation, failure or dismissal cannot grant a reward.
    func receiveProviderEvent(_ event: AtelierRewardedProviderEvent) {
        guard isLocalPreviewEnabled, flow.attemptToken == event.token else { return }
        let token = event.token
        switch event {
        case .loaded:
            guard flow.loadSucceeded(token: token) else { return }
            localPreviewStatus = "The local preview is ready."
            provider?.present(token: token)
        case .presented:
            guard flow.present(token: token) else { return }
            localPreviewStatus = "Simulated preview. No advertiser and no network connection."
        case .earned:
            guard let reward = flow.earned(token: token) else { return }
            switch reward {
            case .roseTrail:
                inventory.roseTrailUnlocked = true
                inventory.useRoseTrail = true
                persistInventory()
                localPreviewStatus = "Rose comet trail unlocked."
            }
        case .dismissed:
            guard flow.dismiss(token: token) else { return }
            closeProvider(token: token)
        case .failed:
            guard flow.fail(token: token) else { return }
            closeProvider(token: token)
        case .clicked:
            break // An interaction is never proof that a reward was earned.
        }
    }

    private func applyGateChange() {
        let oldToken = flow.attemptToken
        if flow.gateChanged(gate) {
            previewPresented = false
            if let oldToken { provider?.cancel(token: oldToken) }
        }
    }

    private func closeProvider(token: UUID) {
        // The flow has already invalidated the token, so a late reply is inert.
        previewPresented = false
        localPreviewStatus = roseTrailUnlocked
            ? "Your unlocked trail remains saved."
            : "The preview ended without unlocking a trail."
        provider?.cancel(token: token)
    }

    private func persistInventory() {
        do {
            defaults.set(try JSONEncoder().encode(inventory), forKey: Self.inventoryKey)
            persistenceIssue = false
        } catch {
            persistenceIssue = true
        }
    }

    #if DEBUG
    func completeLocalPreview(token: UUID) {
        guard attemptToken == token, phase == .presenting,
              let mock = provider as? AtelierMockRewardedProvider else { return }
        mock.simulateEarned(token: token)
    }

    func setLocalPreviewAvailability(_ availability: RewardedAvailability) {
        guard isLocalPreviewEnabled else { return }
        gate.availability = availability
        applyGateChange()
    }
    #endif
}

#if DEBUG
/// A synchronous, local test provider. Simulation methods deliberately allow
/// duplicate and stale callbacks so the controller's defenses can be tested.
@MainActor final class AtelierMockRewardedProvider: AtelierRewardedProvider {
    var eventHandler: (@MainActor (AtelierRewardedProviderEvent) -> Void)?
    private let automaticallyLoads: Bool
    private let automaticallyPresents: Bool
    private var activeToken: UUID?
    private(set) var loadCount = 0
    private(set) var presentationCount = 0
    private(set) var cancelCount = 0
    private(set) var lastRequestedToken: UUID?

    init(automaticallyLoads: Bool = true, automaticallyPresents: Bool = true) {
        self.automaticallyLoads = automaticallyLoads
        self.automaticallyPresents = automaticallyPresents
    }

    func load(token: UUID) {
        activeToken = token
        lastRequestedToken = token
        loadCount += 1
        if automaticallyLoads { simulateLoaded(token: token) }
    }

    func present(token: UUID) {
        guard activeToken == token else { return }
        presentationCount += 1
        if automaticallyPresents { simulatePresented(token: token) }
    }

    func cancel(token: UUID) {
        if activeToken == token { activeToken = nil }
        cancelCount += 1
    }

    func simulateLoaded(token: UUID) { eventHandler?(.loaded(token: token)) }
    func simulatePresented(token: UUID) { eventHandler?(.presented(token: token)) }
    func simulateEarned(token: UUID) { eventHandler?(.earned(token: token)) }
    func simulateDismissed(token: UUID) { eventHandler?(.dismissed(token: token)) }
    func simulateFailure(token: UUID) { eventHandler?(.failed(token: token)) }
    func simulateClick(token: UUID) { eventHandler?(.clicked(token: token)) }
}

struct AtelierTrailStudio: View {
    @Bindable var rewardedCosmetics: AtelierRewardedCosmetics

    var body: some View {
        Form {
            Section {
                Text("Local preview only").font(.headline)
                Text("This is a local test, not an advertisement. There is no advertiser, ad SDK, or network request. Test permission and audience values are simulated; they are not real advertising consent or audience approval.")
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rewardedLocalDisclosure")
            }
            if rewardedCosmetics.roseTrailUnlocked {
                Section("Your trail") {
                    Text("Rose comet trail unlocked")
                        .accessibilityIdentifier("roseTrailUnlocked")
                    Toggle("Use Rose comet trail", isOn: Binding(
                        get: { rewardedCosmetics.useRoseTrail },
                        set: { rewardedCosmetics.toggleRoseTrail($0) }
                    )).accessibilityIdentifier("roseTrailToggle")
                    Text("A color choice only. Calmer visuals and system Reduce Motion still take priority.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if rewardedCosmetics.isLocalPreviewEnabled {
                Section("Rose comet trail") {
                    Text("Try an optional simulated preview to unlock a rose-colored trail. Stages, medals, sparks, guidance, and retries are unaffected.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button { rewardedCosmetics.beginOptionalPreview() } label: {
                        Text("Start local preview").frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .disabled(!rewardedCosmetics.canBeginOptionalPreview)
                    .accessibilityIdentifier("startLocalRewardedPreview")
                }
            }
            Section {
                Text(rewardedCosmetics.offerAvailabilityMessage)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rewardedOfferAvailability")
                if rewardedCosmetics.persistenceIssue {
                    Text("Your trail selection could not be saved.")
                }
            }
            if rewardedCosmetics.isLocalPreviewEnabled {
                Section {
                    Button("Withdraw local preview permission", role: .destructive) {
                        rewardedCosmetics.withdrawLocalPreviewConsent()
                    }.accessibilityIdentifier("withdrawLocalPreviewConsent")
                }
            }
        }
        .navigationTitle("Trail studio")
        .navigationBarTitleDisplayMode(.inline)
        .background {
            if rewardedCosmetics.previewPresented, let token = rewardedCosmetics.attemptToken {
                AtelierRewardedPreviewPresenter(rewardedCosmetics: rewardedCosmetics,
                                                presentationToken: token)
                    .id(token)
            }
        }
    }
}

/// Each presenter owns one immutable token and one independent sheet binding.
/// Replacing the attempt creates a different view identity, so delayed setters
/// from the old presenter cannot acquire the new attempt's token or state.
private struct AtelierRewardedPreviewPresenter: View {
    @Bindable var rewardedCosmetics: AtelierRewardedCosmetics
    let presentationToken: UUID
    @State private var isPresented = true

    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .sheet(isPresented: Binding(
                get: {
                    isPresented && rewardedCosmetics.previewPresented &&
                        rewardedCosmetics.attemptToken == presentationToken
                },
                set: { visible in
                    isPresented = visible
                    if !visible { rewardedCosmetics.cancelPendingOffer(token: presentationToken) }
                }
            )) {
                AtelierRewardedLocalPreview(rewardedCosmetics: rewardedCosmetics,
                                            presentationToken: presentationToken)
            }
    }
}

private struct AtelierRewardedLocalPreview: View {
    @Bindable var rewardedCosmetics: AtelierRewardedCosmetics
    let presentationToken: UUID

    private var isCurrentPresentation: Bool {
        rewardedCosmetics.attemptToken == presentationToken
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("A simulated preview").font(.title).fixedSize(horizontal: false, vertical: true)
                    Text("No advertisement is being shown. No advertiser is involved and no network request is made. Completing this local test sends a simulated earned callback for the Rose comet trail.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rewardedPreviewDisclosure")
                    Text(rewardedCosmetics.localPreviewStatus)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("rewardedPreviewStatus")
                    if isCurrentPresentation &&
                        (rewardedCosmetics.phase == .loading || rewardedCosmetics.phase == .ready) {
                        ProgressView("Preparing local preview")
                    }
                    if isCurrentPresentation && rewardedCosmetics.phase == .presenting {
                        Button { rewardedCosmetics.completeLocalPreview(token: presentationToken) } label: {
                            Text("Complete preview").frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("completeLocalRewardedPreview")
                        Text("Closing now leaves the trail locked. You can continue playing normally.")
                            .fixedSize(horizontal: false, vertical: true)
                    } else if isCurrentPresentation && rewardedCosmetics.phase == .earned {
                        Text("Rose comet trail unlocked")
                            .font(.headline).accessibilityIdentifier("rewardedPreviewUnlocked")
                        Button { rewardedCosmetics.cancelPendingOffer(token: presentationToken) } label: {
                            Text("Done").frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("doneLocalRewardedPreview")
                    }
                }.padding(24)
            }
            .navigationTitle("Local preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", role: .cancel) {
                        rewardedCosmetics.cancelPendingOffer(token: presentationToken)
                    }
                        .accessibilityIdentifier("closeLocalRewardedPreview")
                }
            }
        }
        .onDisappear { rewardedCosmetics.cancelPendingOffer(token: presentationToken) }
    }
}
#endif
