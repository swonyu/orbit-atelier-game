import Foundation
import XCTest
@testable import OrbitCore

final class SessionStorageTests: XCTestCase {
    func testSuccessfulWritePreservesExactBytesAcrossReopen() throws {
        let suite = "OrbitSessionStorageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(ControlledSessionDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let bytes = Data([0, 1, 127, 128, 255])
        XCTAssertTrue(SessionStorage.writeAndVerify(bytes, forKey: "session", in: defaults))
        let reopened = try XCTUnwrap(UserDefaults(suiteName: suite))
        XCTAssertEqual(reopened.data(forKey: "session"), bytes)
    }

    func testDroppedWriteReportsFailureAndKeepsPreviousSave() throws {
        let suite = "OrbitSessionStorageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(ControlledSessionDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = Data("previous verified flight".utf8)
        defaults.set(old, forKey: "session")
        defaults.dropSessionWrites = true
        XCTAssertFalse(SessionStorage.writeAndVerify(Data("new flight".utf8), forKey: "session", in: defaults))
        XCTAssertEqual(defaults.data(forKey: "session"), old)
    }

    func testReadbackMismatchIsNotPresentedAsSaved() throws {
        let suite = "OrbitSessionStorageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(ControlledSessionDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.alterSessionWrites = true
        XCTAssertFalse(SessionStorage.writeAndVerify(Data("complete flight".utf8), forKey: "session", in: defaults))
    }

    func testRetryAfterStorageRecoversSavesLatestFlight() throws {
        let suite = "OrbitSessionStorageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(ControlledSessionDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.dropSessionWrites = true
        let latest = Data("latest paused flight".utf8)
        XCTAssertFalse(SessionStorage.writeAndVerify(latest, forKey: "session", in: defaults))
        defaults.dropSessionWrites = false
        XCTAssertTrue(SessionStorage.writeAndVerify(latest, forKey: "session", in: defaults))
        XCTAssertEqual(defaults.data(forKey: "session"), latest)
    }
}

private final class ControlledSessionDefaults: UserDefaults, @unchecked Sendable {
    var dropSessionWrites = false
    var alterSessionWrites = false
    override func set(_ value: Any?, forKey key: String) {
        if key == "session", dropSessionWrites { return }
        if key == "session", alterSessionWrites {
            super.set(Data("truncated".utf8), forKey: key)
        } else { super.set(value, forKey: key) }
    }
}
