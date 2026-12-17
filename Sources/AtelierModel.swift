import SwiftUI
import Observation
import AVFoundation
import Dispatch
import UIKit

struct AtelierSettings: Codable {
    var sound = true
    var haptics = true
    var reduceMotion = false
    var highContrast = false
}

enum PlayPhase: String, Codable { case ready, flying, paused, won, lost }
enum AtelierSaveRecoveryState: Equatable { case none, preserved, pending, newerVersion }

private struct SavedAtelierVersion: Decodable {
    let version: Int
}

private struct SavedAtelier: Codable {
    var version = 1
    var stageIndex: Int
    var medals: [Int]
    var phase: PlayPhase
    var flight: FlightState?
    var trail: [Vec]
    var angle: Double
    var power: Double
    var attempts: Int
    var guided: Bool
    var onboarded: Bool
}

@MainActor @Observable
final class AtelierModel {
    static let recoveryKeyPrefix = "orbit.atelier.session.recovery.v1."

    var stageIndex = 0
    var medals = Array(repeating: 0, count: Stage.all.count)
    var phase: PlayPhase = .ready
    var engine: Engine?
    var trail: [Vec] = []
    var preview: [Vec] = []
    var previewDocks = false
    var previewSparkCount = 0
    var previewSummary = ""
    var angle = -75.3026807205
    var power = 126.126920808
    var attempts = 0
    var guided = false
    var onboarded = false
    var showOnboarding = false
    var showStages = false
    var showSettings = false
    var dragActive = false
    private var aimID: UUID?
    var settings = AtelierSettings() {
        didSet { saveSettings(); sound.setEnabled(settings.sound) }
    }
    var saveIssue = false
    private(set) var sessionWriteFailed = false
    private(set) var saveRecoveryState: AtelierSaveRecoveryState = .none
    private var pendingRecoveryData: Data?
    private var ticks = 0
    private let defaults: UserDefaults
    let rewardedCosmetics: AtelierRewardedCosmetics
    private let saveKey = "orbit.atelier.session.v1"
    private let settingsKey = "orbit.atelier.settings.v1"
    private let sound = AtelierSound()

    var stage: Stage { Stage.all[stageIndex] }
    var velocity: Vec {
        Vec(cos(angle * .pi / 180) * power, sin(angle * .pi / 180) * power)
    }
    var collected: Int { engine?.collected.count ?? 0 }
    var completed: Int { medals.filter { $0 > 0 }.count }
    var unlocked: Int { min(Stage.all.count - 1, (medals.lastIndex(where: { $0 > 0 }) ?? -1) + 1) }
    var totalMedals: Int { medals.reduce(0, +) }
    var canAim: Bool { phase == .ready }
    var statusText: String {
        switch phase {
        case .ready: return "Pull back from your craft. Release to launch."
        case .flying: return "Follow the arc. Your dock is the open ring."
        case .paused: return "Flight paused. Continue when you’re ready."
        case .won: return "Docked safely. A little light, brought home."
        case .lost: return "Every orbit is a sketch. Try a new line."
        }
    }

    var saveStatusMessage: String? {
        switch saveRecoveryState {
        case .newerVersion:
            return "Temporary session. Your newer save is protected; new progress will not be saved in this version."
        case .pending:
            return "Temporary session. Your previous save is protected until a recovery copy can be kept."
        case .none, .preserved:
            return sessionWriteFailed
                ? "Your latest progress could not be saved. Try saving again before closing the app."
                : nil
        }
    }
    var pauseSaveMessage: String {
        saveStatusMessage ?? "Your flight is paused. Continue from here whenever you’re ready."
    }
    var canRetrySave: Bool { saveRecoveryState != .newerVersion }

    init(defaults: UserDefaults = .standard,
         rewardedMode: AtelierRewardedMode = .currentProcess(),
         rewardedProvider: (any AtelierRewardedProvider)? = nil) {
        self.defaults = defaults
        rewardedCosmetics = AtelierRewardedCosmetics(defaults: defaults, mode: rewardedMode,
                                                     provider: rewardedProvider)
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ui-reset") {
            defaults.removeObject(forKey: saveKey)
            defaults.removeObject(forKey: settingsKey)
        }
        #endif
        if let data = defaults.data(forKey: settingsKey), let saved = try? JSONDecoder().decode(AtelierSettings.self, from: data) {
            settings = saved
        }
        if let data = defaults.data(forKey: saveKey) {
            if let header = try? JSONDecoder().decode(SavedAtelierVersion.self, from: data), header.version > 1 {
                // A newer schema may not decode as today's save type at all.
                // Keep it active; this older build may only play in memory.
                preserveRejectedSession(data)
                saveRecoveryState = .newerVersion
            } else if let saved = try? JSONDecoder().decode(SavedAtelier.self, from: data), saved.version == 1,
               Stage.all.indices.contains(saved.stageIndex), saved.angle.isFinite, saved.power.isFinite {
                // Keep the exact input before repairing any recognized fields.
                if saved.medals.count != Stage.all.count || saved.medals.contains(where: { !(0...3).contains($0) }) ||
                    !(-180...180).contains(saved.angle) || !(70...260).contains(saved.power) || saved.attempts < 0 ||
                    saved.trail.count > 600 || !saved.trail.allSatisfy(\.isFinite) {
                    preserveRejectedSession(data)
                }
                stageIndex = saved.stageIndex
                medals = Stage.all.indices.map { $0 < saved.medals.count ? min(3, max(0, saved.medals[$0])) : 0 }
                angle = min(180, max(-180, saved.angle))
                power = min(260, max(70, saved.power))
                attempts = max(0, saved.attempts)
                guided = saved.guided
                onboarded = saved.onboarded
                trail = Array(saved.trail.filter(\.isFinite).suffix(600))
                if let flight = saved.flight {
                    if Self.canRestore(flight, in: stage, phase: saved.phase) {
                        engine = Engine(stage: stage, state: flight)
                        switch flight.status {
                        case .docked: phase = .won
                        case .lost: phase = .lost
                        case .flying: phase = .paused
                        }
                    } else {
                        preserveRejectedSession(data)
                        trail = []
                    }
                } else if saved.phase != .ready {
                    // An interrupted or completed flight must include its state.
                    preserveRejectedSession(data)
                    trail = []
                }
            } else {
                preserveRejectedSession(data)
            }
        }
        showOnboarding = !onboarded
        sound.setEnabled(settings.sound)
        refreshPreview()
    }

    private static func canRestore(_ flight: FlightState, in stage: Stage, phase: PlayPhase) -> Bool {
        guard flight.position.isFinite, flight.velocity.isFinite, flight.elapsed.isFinite,
              flight.elapsed >= 0, flight.elapsed <= Engine.maximumFlightTime,
              flight.collected.allSatisfy({ stage.sparks.indices.contains($0) }) else { return false }
        switch phase {
        case .ready: return false
        case .flying, .paused: return flight.status == .flying
        case .won: return flight.status == .docked
        case .lost: return flight.status == .lost
        }
    }

    private func preserveRejectedSession(_ data: Data) {
        pendingRecoveryData = data
        saveRecoveryState = .pending
        saveIssue = true
        _ = preservePendingRecovery()
    }

    @discardableResult
    private func preservePendingRecovery() -> Bool {
        guard let data = pendingRecoveryData else { return true }
        // Identical originals share a recovery copy; distinct originals never
        // replace one another. These keys are independent of settings/cosmetics.
        let alreadyPreserved = defaults.dictionaryRepresentation().contains { entry in
            entry.key.hasPrefix(Self.recoveryKeyPrefix) && (entry.value as? Data) == data
        }
        if !alreadyPreserved {
            var key = Self.recoveryKeyPrefix + UUID().uuidString
            while defaults.object(forKey: key) != nil {
                key = Self.recoveryKeyPrefix + UUID().uuidString
            }
            defaults.set(data, forKey: key)
            guard defaults.data(forKey: key) == data else {
                // The initial recovery warning was already shown. Autosaves
                // must leave a dismissed warning quiet while the status persists.
                saveRecoveryState = .pending
                return false
            }
        }
        pendingRecoveryData = nil
        saveRecoveryState = .preserved
        return true
    }

    func refreshPreview() {
        preview = Engine.preview(stage: stage, velocity: velocity)
        var prediction = Engine(stage: stage, velocity: velocity)
        for _ in 0..<1500 {
            prediction.step()
            if prediction.status != .flying { break }
        }
        previewDocks = prediction.status == .docked
        previewSparkCount = prediction.collected.count
        previewSummary = previewDocks
            ? "Preview reaches the dock with \(previewSparkCount) of \(stage.sparks.count) sparks in \(String(format: "%.1f", prediction.elapsed)) seconds."
            : "Preview misses a safe dock, collecting \(previewSparkCount) of \(stage.sparks.count) sparks. Adjust angle or power."
    }

    func setAngle(_ value: Double) {
        guard canAim, value.isFinite else { return }
        cancelAim(); angle = min(180, max(-180, value)); guided = false; refreshPreview(); save()
    }
    func setPower(_ value: Double) {
        guard canAim, value.isFinite else { return }
        cancelAim(); power = min(260, max(70, value)); guided = false; refreshPreview(); save()
    }

    func cancelAim() {
        aimID = nil
        dragActive = false
    }

    func cancelAim(id: UUID) {
        guard aimID == id else { return }
        cancelAim()
    }

    @discardableResult
    func beginAim(id: UUID, from start: Vec) -> Bool {
        guard canAim, aimID == nil, start.isFinite,
              start.distance(to: stage.start) < 65 else { return false }
        aimID = id
        dragActive = false
        return true
    }

    func updateAim(id: UUID, at point: Vec) {
        // Only a new native .began event can create an aim session.
        guard aimID == id else { return }
        guard canAim, point.isFinite else { cancelAim(); return }
        let delta = stage.start - point
        let distance = delta.length
        guard distance.isFinite else { cancelAim(); return }
        // Keep the gesture, but disarm a release inside the dead zone.
        guard distance > 8 else { dragActive = false; return }
        angle = atan2(delta.y, delta.x) * 180 / .pi
        power = min(260, max(70, distance * 2.2))
        guided = false
        dragActive = true
        refreshPreview()
    }

    func endAim(id: UUID, at point: Vec) {
        guard aimID == id else { return }
        defer { cancelAim(id: id) }
        // Revalidate the actual release, even without a final change callback.
        updateAim(id: id, at: point)
        if aimID == id, dragActive { launch() }
    }

    func alignGuide() {
        guard canAim else { return }
        cancelAim()
        angle = atan2(stage.solution.y, stage.solution.x) * 180 / .pi
        power = stage.solution.length
        guided = true
        refreshPreview()
        feedback(.light)
        save()
    }

    func launch() {
        guard canAim else { return }
        cancelAim()
        engine = Engine(stage: stage, velocity: velocity)
        trail = [stage.start]
        phase = .flying
        if attempts < Int.max { attempts += 1 }
        ticks = 0
        feedback(.medium)
        play(.launch)
        save()
    }

    func tick() {
        guard phase == .flying, var flight = engine else { return }
        let previous = flight.collected.count
        flight.step()
        flight.step()
        ticks += 1
        engine = flight
        if ticks % 3 == 0 { trail.append(flight.position) }
        if trail.count > 600 { trail.removeFirst(trail.count - 600) }
        if flight.collected.count > previous { feedback(.light); play(.spark) }
        if flight.status == .docked {
            medals[stageIndex] = max(medals[stageIndex], flight.medal)
            phase = .won
            feedback(.heavy)
            play(.dock)
            save()
            UIAccessibility.post(notification: .announcement, argument: "Docked. \(flight.collected.count) of \(stage.sparks.count) sparks. \(flight.medal) medals. Next stage unlocked.")
        } else if flight.status == .lost {
            phase = .lost
            feedback(.soft)
            play(.lost)
            save()
            UIAccessibility.post(notification: .announcement, argument: "Flight ended. Retry to adjust your course.")
        } else if ticks % 60 == 0 { save() }
    }

    func sceneActivityChanged(_ active: Bool) {
        rewardedCosmetics.sceneActivityChanged(active)
        sound.setSceneActive(active)
        if !active { pause(); save() }
    }

    func pause() {
        cancelAim()
        sound.stop()
        if phase == .flying { phase = .paused; save() }
    }
    func resume() {
        guard phase == .paused else { return }
        phase = .flying
        save()
    }
    func retry() {
        rewardedCosmetics.cancelPendingOffer()
        cancelAim()
        sound.stop()
        engine = nil
        trail = []
        phase = .ready
        refreshPreview()
        save()
    }
    func selectStage(_ index: Int) {
        guard Stage.all.indices.contains(index), index <= unlocked else { return }
        stageIndex = index
        attempts = 0
        guided = false
        angle = atan2(stage.dock.y - stage.start.y, stage.dock.x - stage.start.x) * 180 / .pi
        power = stage.solution.length
        retry()
        showStages = false
    }
    func next() {
        if stageIndex + 1 < Stage.all.count { selectStage(stageIndex + 1) }
        else { showStages = true }
    }
    func finishOnboarding() {
        onboarded = true
        showOnboarding = false
        save()
    }
    func resetProgress() {
        medals = Array(repeating: 0, count: Stage.all.count)
        stageIndex = 0
        attempts = 0
        guided = false
        angle = atan2(stage.dock.y - stage.start.y, stage.dock.x - stage.start.x) * 180 / .pi
        power = stage.solution.length
        retry()
    }
    func save() {
        // Even a retained recovery copy does not authorize a schema downgrade.
        guard saveRecoveryState != .newerVersion else { return }
        let saved = SavedAtelier(stageIndex: stageIndex, medals: medals, phase: phase, flight: engine?.state, trail: trail,
                                 angle: angle, power: power, attempts: attempts, guided: guided, onboarded: onboarded)
        do {
            let data = try JSONEncoder().encode(saved)
            // A failed recovery write leaves the original session untouched.
            guard preservePendingRecovery() else { return }
            let hadWriteFailure = sessionWriteFailed
            sessionWriteFailed = !SessionStorage.writeAndVerify(data, forKey: saveKey, in: defaults)
            // Announce a new failure episode once. The persistent status stays
            // visible after dismissal; autosaves must not interrupt play again.
            if sessionWriteFailed && !hadWriteFailure { saveIssue = true }
            else if !sessionWriteFailed && hadWriteFailure { saveIssue = false }
        }
        catch {
            if !sessionWriteFailed { saveIssue = true }
            sessionWriteFailed = true
        }
    }
    private func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: settingsKey) }
    }
    private func feedback(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        if settings.haptics { UIImpactFeedbackGenerator(style: style).impactOccurred() }
    }
    private func play(_ cue: AtelierSound.Cue) { if settings.sound { sound.play(cue) } }
}

// Mutable AVFoundation state belongs exclusively to audioQueue. The only
// cross-queue state is PlaybackGate, protected by its short-lived lock.
final class AtelierSound: @unchecked Sendable {
    enum Cue: Hashable, Sendable { case launch, spark, dock, lost }
    private let audioQueue = DispatchQueue(label: "com.salehalayed.orbitatelier.audio", qos: .userInitiated)
    private let gate = PlaybackGate()
    private var players: [Cue: AVAudioPlayer] = [:]
    private var configured = false
    private var sessionActive = false
    private var playingToken: UUID?

    func setEnabled(_ enabled: Bool) {
        if gate.update(enabled: enabled) { retireInvalidPlayback() }
    }

    func setSceneActive(_ active: Bool) {
        if gate.update(active: active) { retireInvalidPlayback() }
    }

    func stop() {
        gate.invalidate()
        retireInvalidPlayback()
    }

    func play(_ cue: Cue) {
        guard let token = gate.token() else { return }
        audioQueue.async { [self] in playQueued(cue, token: token) }
    }

    private func retireInvalidPlayback() {
        audioQueue.async { [self] in
            if let token = playingToken, gate.isCurrent(token) { return }
            stopQueued()
        }
    }

    private func playQueued(_ cue: Cue, token: UUID) {
        guard gate.isCurrent(token) else { return }
        if playingToken != token { stopQueued() }
        playingToken = token
        do {
            // Synthesize and decode each original cue only once.
            let player: AVAudioPlayer
            if let cached = players[cue] { player = cached }
            else {
                player = try AVAudioPlayer(data: Self.makeWAV(cue))
                players[cue] = player
            }
            guard gate.isCurrent(token) else { stopQueued(); return }
            let session = AVAudioSession.sharedInstance()
            if !configured {
                try session.setCategory(.ambient, options: .mixWithOthers)
                configured = true
            }
            if !sessionActive {
                try session.setActive(true)
                sessionActive = true
            }
            // Setup may block. A toggle/background event invalidates the token
            // immediately, without waiting for this queue or any audio API.
            guard gate.isCurrent(token) else { stopQueued(); return }
            player.currentTime = 0
            _ = player.play()
            guard gate.isCurrent(token) else { stopQueued(); return }
            audioQueue.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                if !self.players.values.contains(where: { $0.isPlaying }) { self.stopQueued() }
            }
        } catch {
            stopQueued() // Optional sound must never block or fail gameplay.
        }
    }

    private func stopQueued() {
        for player in players.values { player.stop() }
        playingToken = nil
        if sessionActive {
            try? AVAudioSession.sharedInstance().setActive(false)
            sessionActive = false
        }
    }

    private static func makeWAV(_ cue: Cue) -> Data {
        let frequency: Double
        let duration: Double
        switch cue {
        case .launch: frequency = 220; duration = 0.16
        case .spark: frequency = 880; duration = 0.18
        case .dock: frequency = 523.25; duration = 0.6
        case .lost: frequency = 146.83; duration = 0.22
        }
        let rate = 22050
        let count = Int(Double(rate) * duration)
        var samples = Data()
        for i in 0..<count {
            let t = Double(i) / Double(rate)
            let envelope = min(1, t * 50) * pow(1 - t / duration, 2)
            let chord = sin(2 * .pi * frequency * t) + (cue == .dock ? 0.5 * sin(2 * .pi * frequency * 1.5 * t) : 0)
            var sample = Int16(chord * envelope * 6500).littleEndian
            withUnsafeBytes(of: &sample) { samples.append(contentsOf: $0) }
        }
        var wav = Data()
        func text(_ string: String) { wav.append(contentsOf: string.utf8) }
        func word<T: FixedWidthInteger>(_ value: T) {
            var number = value.littleEndian
            withUnsafeBytes(of: &number) { wav.append(contentsOf: $0) }
        }
        text("RIFF"); word(UInt32(samples.count + 36)); text("WAVEfmt "); word(UInt32(16))
        word(UInt16(1)); word(UInt16(1)); word(UInt32(rate)); word(UInt32(rate * 2)); word(UInt16(2)); word(UInt16(16))
        text("data"); word(UInt32(samples.count)); wav.append(samples)
        return wav
    }

    private final class PlaybackGate: @unchecked Sendable {
        private let lock = NSLock()
        private var enabled = true
        private var active = false
        private var revision = UUID()

        func update(enabled: Bool? = nil, active: Bool? = nil) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            let newEnabled = enabled ?? self.enabled
            let newActive = active ?? self.active
            guard newEnabled != self.enabled || newActive != self.active else { return false }
            self.enabled = newEnabled
            self.active = newActive
            revision = UUID()
            return true
        }

        func invalidate() {
            lock.lock()
            defer { lock.unlock() }
            revision = UUID()
        }

        func token() -> UUID? {
            lock.lock()
            defer { lock.unlock() }
            return enabled && active ? revision : nil
        }

        func isCurrent(_ token: UUID) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return enabled && active && revision == token
        }
    }
}
