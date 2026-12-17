import XCTest
@testable import OrbitAtelier

@MainActor final class AtelierModelTests: XCTestCase {
    private var suite = ""
    private var storage: UserDefaults!
    private let sessionKey = "orbit.atelier.session.v1"

    private func recoveryCopies(in defaults: UserDefaults? = nil) -> [String: Data] {
        let entries = (defaults ?? storage!).dictionaryRepresentation().compactMap { entry -> (String, Data)? in
            guard entry.key.hasPrefix(AtelierModel.recoveryKeyPrefix),
                  let data = entry.value as? Data else { return nil }
            return (entry.key, data)
        }
        return Dictionary(uniqueKeysWithValues: entries)
    }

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
        XCTAssertFalse(restored.saveIssue)
        XCTAssertEqual(restored.saveRecoveryState, .none)
        XCTAssertTrue(recoveryCopies().isEmpty)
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

    func testCorruptSessionBytesSurviveNewPlayAndRelaunch() throws {
        let original = Data([0xff, 0x00, 0x7b, 0x22, 0x01])
        storage.set(original, forKey: sessionKey)

        let recovered = silentModel()
        XCTAssertTrue(recovered.saveIssue)
        XCTAssertEqual(recovered.saveRecoveryState, .preserved)
        XCTAssertEqual(storage.data(forKey: sessionKey), original,
                       "Loading must not replace the rejected input")
        XCTAssertEqual(Array(recoveryCopies().values), [original])

        recovered.finishOnboarding()
        recovered.alignGuide()
        recovered.launch()
        for _ in 0..<40 { recovered.tick() }
        recovered.pause()
        let expectedFlight = try XCTUnwrap(recovered.engine?.state)

        let reopenedStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = AtelierModel(defaults: reopenedStorage)
        XCTAssertEqual(reopened.phase, .paused)
        XCTAssertEqual(reopened.engine?.state, expectedFlight)
        XCTAssertFalse(reopened.saveIssue)
        XCTAssertEqual(reopened.saveRecoveryState, .none)
        XCTAssertNotEqual(reopenedStorage.data(forKey: sessionKey), original)
        XCTAssertEqual(Array(recoveryCopies(in: reopenedStorage).values), [original])
    }

    func testFutureVersionBytesAndUnknownFieldsSurviveNewPlayAndRelaunch() throws {
        let first = silentModel()
        first.finishOnboarding()
        let data = try XCTUnwrap(storage.data(forKey: sessionKey))
        var saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        saved["version"] = 2
        saved["futureChapter"] = ["title": "Keep the original", "coordinates": [11, 37, 92]] as [String: Any]
        let original = try JSONSerialization.data(withJSONObject: saved, options: [.prettyPrinted, .sortedKeys])
        storage.set(original, forKey: sessionKey)

        let recovered = AtelierModel(defaults: storage)
        XCTAssertTrue(recovered.saveIssue)
        XCTAssertEqual(recovered.saveRecoveryState, .newerVersion)
        XCTAssertEqual(storage.data(forKey: sessionKey), original)
        recovered.finishOnboarding()
        recovered.alignGuide()
        XCTAssertEqual(storage.data(forKey: sessionKey), original)
        recovered.launch()
        for _ in 0..<40 { recovered.tick() }
        recovered.save()
        XCTAssertEqual(storage.data(forKey: sessionKey), original)
        recovered.pause()
        recovered.resetProgress()
        XCTAssertEqual(storage.data(forKey: sessionKey), original,
                       "An older build must not replace a newer save, even after Reset progress")

        let reopenedStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = AtelierModel(defaults: reopenedStorage)
        XCTAssertEqual(reopened.phase, .ready)
        XCTAssertTrue(reopened.saveIssue)
        XCTAssertEqual(reopened.saveRecoveryState, .newerVersion)
        XCTAssertEqual(reopenedStorage.data(forKey: sessionKey), original)
        XCTAssertEqual(Array(recoveryCopies(in: reopenedStorage).values), [original],
                       "Unknown fields and exact byte formatting must survive recovery")
    }

    func testFutureVersionWithUnknownSchemaBlocksReplacementWithoutDecodingOldFields() throws {
        let original = Data(#"{"version":7,"newStorage":{"unrecognized":"preserve me"}}"#.utf8)
        storage.set(original, forKey: sessionKey)
        let recovered = silentModel()
        XCTAssertEqual(recovered.saveRecoveryState, .newerVersion)
        recovered.finishOnboarding()
        recovered.alignGuide()
        recovered.launch()
        recovered.pause()
        recovered.resetProgress()
        XCTAssertEqual(storage.data(forKey: sessionKey), original)
        let reopenedStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = AtelierModel(defaults: reopenedStorage)
        XCTAssertEqual(reopened.saveRecoveryState, .newerVersion)
        XCTAssertEqual(reopenedStorage.data(forKey: sessionKey), original)
        XCTAssertEqual(Array(recoveryCopies(in: reopenedStorage).values), [original])
    }

    func testDistinctRejectedSessionsRetainBothOriginalsWithoutDuplicateCopies() throws {
        let first = Data("first truncated session: {".utf8)
        let second = Data("second truncated session: [".utf8)
        var firstCopies: [String: Data] = [:]
        for (index, original) in [first, second, first].enumerated() {
            storage.set(original, forKey: sessionKey)
            let recovered = AtelierModel(defaults: storage)
            XCTAssertEqual(recovered.saveRecoveryState, .preserved)
            let copies = recoveryCopies()
            if index == 0 { firstCopies = copies }
            for (key, data) in firstCopies {
                XCTAssertEqual(copies[key], data, "An earlier recovery key must never be overwritten")
            }
            XCTAssertEqual(copies.count, index == 0 ? 1 : 2)
            recovered.finishOnboarding()
        }

        let reopenedStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = AtelierModel(defaults: reopenedStorage)
        XCTAssertFalse(reopened.saveIssue)
        XCTAssertEqual(Set(recoveryCopies(in: reopenedStorage).values), Set([first, second]))
    }

    func testInvalidFlightPreservesWholeSessionAndKeepsProgressSettingsAndCosmetics() throws {
        let first = silentModel()
        first.settings.reduceMotion = true
        first.settings.highContrast = true
        first.finishOnboarding()
        first.alignGuide()
        first.launch()
        for _ in 0..<400 { first.tick() }
        XCTAssertEqual(first.medals[0], 3)
        first.next()
        XCTAssertEqual(first.stageIndex, 1)
        first.alignGuide()
        first.launch()
        for _ in 0..<35 { first.tick() }
        first.pause()
        let data = try XCTUnwrap(storage.data(forKey: sessionKey))
        let valid = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let settingsData = try XCTUnwrap(storage.data(forKey: "orbit.atelier.settings.v1"))
        let cosmeticData = Data(#"{"version":1,"roseTrailUnlocked":true,"useRoseTrail":false}"#.utf8)
        storage.set(cosmeticData, forKey: AtelierRewardedCosmetics.inventoryKey)
        var originals: [Data] = []

        for problem in ["negative elapsed", "elapsed beyond limit", "invalid spark", "missing flight", "phase mismatch"] {
            var saved = valid
            var flight = try XCTUnwrap(saved["flight"] as? [String: Any])
            switch problem {
            case "negative elapsed": flight["elapsed"] = -1
            case "elapsed beyond limit": flight["elapsed"] = Engine.maximumFlightTime + 1
            case "invalid spark": flight["collected"] = [0, Stage.all[first.stageIndex].sparks.count]
            case "phase mismatch": flight["status"] = "docked"
            default: break
            }
            if problem == "missing flight" { saved.removeValue(forKey: "flight") }
            else { saved["flight"] = flight }
            let original = try JSONSerialization.data(withJSONObject: saved, options: .sortedKeys)
            originals.append(original)
            storage.set(original, forKey: sessionKey)

            let recovered = AtelierModel(defaults: storage)
            XCTAssertTrue(recovered.saveIssue, problem)
            XCTAssertEqual(recovered.saveRecoveryState, .preserved, problem)
            XCTAssertEqual(storage.data(forKey: sessionKey), original, problem)
            XCTAssertEqual(recovered.phase, .ready, problem)
            XCTAssertNil(recovered.engine, problem)
            XCTAssertTrue(recovered.trail.isEmpty, problem)
            XCTAssertEqual(recovered.stageIndex, first.stageIndex, problem)
            XCTAssertEqual(recovered.medals, first.medals, problem)
            XCTAssertFalse(recovered.showOnboarding, problem)
            XCTAssertFalse(recovered.settings.sound, problem)
            XCTAssertFalse(recovered.settings.haptics, problem)
            XCTAssertTrue(recovered.settings.reduceMotion, problem)
            XCTAssertTrue(recovered.settings.highContrast, problem)
            XCTAssertTrue(recovered.rewardedCosmetics.roseTrailUnlocked, problem)
            XCTAssertFalse(recovered.rewardedCosmetics.useRoseTrail, problem)
            recovered.alignGuide()
            recovered.launch()
            recovered.pause()
            XCTAssertEqual(storage.data(forKey: "orbit.atelier.settings.v1"), settingsData, problem)
            XCTAssertEqual(storage.data(forKey: AtelierRewardedCosmetics.inventoryKey), cosmeticData, problem)
        }

        let reopenedStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = AtelierModel(defaults: reopenedStorage)
        XCTAssertEqual(reopened.phase, .paused)
        XCTAssertFalse(reopened.saveIssue)
        XCTAssertEqual(reopened.medals, first.medals)
        XCTAssertTrue(reopened.rewardedCosmetics.roseTrailUnlocked)
        XCTAssertEqual(Set(recoveryCopies(in: reopenedStorage).values), Set(originals))
    }

    func testSessionRepairsPreserveOriginalBeforeClampingRecognizedFields() throws {
        let first = silentModel()
        first.finishOnboarding()
        let data = try XCTUnwrap(storage.data(forKey: sessionKey))
        var saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        saved["angle"] = 400
        saved["power"] = -10
        saved["attempts"] = -4
        let original = try JSONSerialization.data(withJSONObject: saved, options: .sortedKeys)
        storage.set(original, forKey: sessionKey)

        let recovered = AtelierModel(defaults: storage)
        XCTAssertEqual(recovered.saveRecoveryState, .preserved)
        XCTAssertEqual(recovered.angle, 180)
        XCTAssertEqual(recovered.power, 70)
        XCTAssertEqual(recovered.attempts, 0)
        recovered.save()
        XCTAssertEqual(Array(recoveryCopies().values), [original])
        XCTAssertNotEqual(storage.data(forKey: sessionKey), original)
    }

    func testAimRejectsNonfiniteValuesAndClampsFiniteBounds() {
        let model = silentModel()
        model.alignGuide()
        let angle = model.angle
        let power = model.power
        let preview = model.preview
        for invalid in [Double.nan, Double.infinity, -Double.infinity] {
            model.setAngle(invalid)
            model.setPower(invalid)
            XCTAssertEqual(model.angle, angle)
            XCTAssertEqual(model.power, power)
            XCTAssertEqual(model.preview, preview)
        }
        model.setAngle(900); model.setPower(-100)
        XCTAssertEqual(model.angle, 180)
        XCTAssertEqual(model.power, 70)
        model.setAngle(-900); model.setPower(900)
        XCTAssertEqual(model.angle, -180)
        XCTAssertEqual(model.power, 260)
        XCTAssertTrue(model.velocity.isFinite)
        model.launch()
        XCTAssertEqual(model.phase, .flying)
        XCTAssertFalse(model.saveIssue)
    }

    func testLateAimControlCallbacksCannotChangeFlightOrPausedAim() throws {
        let model = silentModel()
        model.alignGuide(); model.launch()
        for _ in 0..<20 { model.tick() }
        let angle = model.angle
        let power = model.power
        let flight = try XCTUnwrap(model.engine?.state)
        for paused in [false, true] {
            if paused { model.pause() }
            model.setAngle(0); model.setPower(250)
            XCTAssertEqual(model.angle, angle)
            XCTAssertEqual(model.power, power)
            XCTAssertEqual(model.engine?.state, flight)
        }
    }

    func testDroppedSessionWriteIsVisibleAndRetryKeepsCurrentFlight() throws {
        let controlled = try XCTUnwrap(SessionWriteRejectingDefaults(suiteName: suite))
        let model = AtelierModel(defaults: controlled)
        model.settings.sound = false; model.settings.haptics = false
        model.finishOnboarding()
        let previous = try XCTUnwrap(controlled.data(forKey: sessionKey))
        controlled.rejectSessionWrites = true
        model.alignGuide(); model.launch()
        for _ in 0..<20 { model.tick() }
        model.pause()
        let flight = try XCTUnwrap(model.engine?.state)
        XCTAssertTrue(model.sessionWriteFailed)
        XCTAssertTrue(model.saveIssue)
        XCTAssertNotNil(model.saveStatusMessage)
        XCTAssertTrue(model.pauseSaveMessage.contains("could not be saved"))
        XCTAssertEqual(controlled.data(forKey: sessionKey), previous)
        controlled.rejectSessionWrites = false
        model.save()
        XCTAssertFalse(model.sessionWriteFailed)
        XCTAssertNil(model.saveStatusMessage)
        XCTAssertFalse(model.saveIssue)
        XCTAssertEqual(model.engine?.state, flight)
        let restored = AtelierModel(defaults: controlled)
        XCTAssertEqual(restored.phase, .paused)
        XCTAssertEqual(restored.engine?.state, flight)
    }

    func testDismissedSaveFailureStaysQuietUntilRecoveryAndANewFailure() throws {
        let controlled = try XCTUnwrap(SessionWriteRejectingDefaults(suiteName: suite))
        let model = AtelierModel(defaults: controlled)
        model.settings.sound = false; model.settings.haptics = false
        model.finishOnboarding()
        controlled.rejectSessionWrites = true
        model.alignGuide(); model.launch()
        XCTAssertTrue(model.saveIssue)
        model.saveIssue = false

        model.save()
        for _ in 0..<60 { model.tick() }
        XCTAssertFalse(model.saveIssue, "Autosaving must not reopen an acknowledged failure")
        XCTAssertTrue(model.sessionWriteFailed)
        XCTAssertNotNil(model.saveStatusMessage)

        controlled.rejectSessionWrites = false
        model.save()
        XCTAssertFalse(model.sessionWriteFailed)
        XCTAssertNil(model.saveStatusMessage)
        XCTAssertFalse(model.saveIssue)

        controlled.rejectSessionWrites = true
        model.pause()
        XCTAssertTrue(model.sessionWriteFailed)
        XCTAssertTrue(model.saveIssue, "A new failure after a successful save must be announced")
    }

    func testDismissedRecoveryFailureStaysQuietAndCanRetryInSameSession() throws {
        let original = Data("unreadable original".utf8)
        storage.set(original, forKey: sessionKey)
        let controlled = try XCTUnwrap(RecoveryWriteRejectingDefaults(suiteName: suite))
        let model = AtelierModel(defaults: controlled)
        model.settings.sound = false; model.settings.haptics = false
        XCTAssertEqual(model.saveRecoveryState, .pending)
        XCTAssertTrue(model.saveIssue)
        model.saveIssue = false

        model.finishOnboarding(); model.alignGuide(); model.launch(); model.pause(); model.save()
        XCTAssertFalse(model.saveIssue, "Temporary play must not repeatedly interrupt with the same warning")
        XCTAssertNotNil(model.saveStatusMessage)
        XCTAssertEqual(controlled.data(forKey: sessionKey), original)

        controlled.rejectRecoveryWrites = false
        model.save()
        XCTAssertEqual(model.saveRecoveryState, .preserved)
        XCTAssertFalse(model.saveIssue)
        XCTAssertNil(model.saveStatusMessage)
        XCTAssertEqual(Array(recoveryCopies(in: controlled).values), [original])
        XCTAssertNotEqual(controlled.data(forKey: sessionKey), original)
    }

    func testNewerSaveRemainsProtectedAndTemporaryStatusSurvivesDismissal() {
        let original = Data(#"{"version":7,"future":"keep this"}"#.utf8)
        storage.set(original, forKey: sessionKey)
        let model = silentModel()
        model.saveIssue = false
        model.finishOnboarding(); model.alignGuide(); model.launch(); model.pause()
        XCTAssertEqual(model.saveRecoveryState, .newerVersion)
        XCTAssertNotNil(model.saveStatusMessage)
        XCTAssertTrue(model.pauseSaveMessage.contains("Temporary session"))
        XCTAssertFalse(model.canRetrySave)
        XCTAssertEqual(storage.data(forKey: sessionKey), original)
        XCTAssertFalse(model.statusText.contains("saved"))
    }

    func testUnavailableRecoveryStorageLeavesRejectedOriginalInPlace() throws {
        let original = Data("unreadable but irreplaceable session".utf8)
        storage.set(original, forKey: sessionKey)
        let rejectingStorage = try XCTUnwrap(RecoveryWriteRejectingDefaults(suiteName: suite))
        let recovered = AtelierModel(defaults: rejectingStorage)
        recovered.settings.sound = false
        recovered.settings.haptics = false
        XCTAssertEqual(recovered.saveRecoveryState, .pending)
        XCTAssertTrue(recovered.saveIssue)
        recovered.finishOnboarding()
        recovered.alignGuide()
        recovered.launch()
        recovered.pause()
        XCTAssertEqual(rejectingStorage.data(forKey: sessionKey), original,
                       "New play must not destroy a session whose recovery copy could not be retained")
        XCTAssertTrue(recoveryCopies(in: rejectingStorage).isEmpty)

        // A later launch with functioning local storage can retain the original
        // and resume saving; the failure does not permanently disable recovery.
        let reopenedStorage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let reopened = AtelierModel(defaults: reopenedStorage)
        XCTAssertEqual(reopened.saveRecoveryState, .preserved)
        reopened.finishOnboarding()
        XCTAssertEqual(Array(recoveryCopies(in: reopenedStorage).values), [original])
        XCTAssertNotEqual(reopenedStorage.data(forKey: sessionKey), original)
    }
}

private final class RecoveryWriteRejectingDefaults: UserDefaults, @unchecked Sendable {
    var rejectRecoveryWrites = true
    override func set(_ value: Any?, forKey defaultName: String) {
        if rejectRecoveryWrites, defaultName.hasPrefix("orbit.atelier.session.recovery.v1.") { return }
        super.set(value, forKey: defaultName)
    }
}

private final class SessionWriteRejectingDefaults: UserDefaults, @unchecked Sendable {
    var rejectSessionWrites = false
    override func set(_ value: Any?, forKey key: String) {
        if key == "orbit.atelier.session.v1", rejectSessionWrites { return }
        super.set(value, forKey: key)
    }
}
