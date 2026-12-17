import XCTest
@testable import OrbitCore

final class OrbitCoreTests: XCTestCase {
    private func finish(_ initial: Engine, limit: Int = 1_500) -> Engine {
        var engine = initial
        for _ in 0..<limit {
            guard engine.status == .flying else { break }
            engine.step()
        }
        return engine
    }
    private func stage(start: Vec = Vec(50, 400), dock: Vec = Vec(300, 100),
                       dockRadius: Double = 22, wells: [GravityWell] = [],
                       sparks: [Vec] = [], par: Double = 8) -> Stage {
        Stage(id: 0, title: "Test", chapter: "Test", note: "", start: start, dock: dock,
              dockRadius: dockRadius, wells: wells, sparks: sparks, parTime: par)
    }

    func testAllTwentyFourStagesHaveThreeMedalSolution() {
        XCTAssertEqual(Stage.all.count, 24)
        XCTAssertEqual(Set(Stage.all.map(\.chapter)).count, 4)
        for stage in Stage.all {
            let result = finish(Engine(stage: stage, velocity: stage.solution))
            XCTAssertEqual(result.status, .docked, "Stage \(stage.id + 1): \(stage.title)")
            XCTAssertEqual(result.collected.count, 3, stage.title)
            XCTAssertEqual(result.medal, 3, stage.title)
            XCTAssertLessThanOrEqual(result.elapsed, stage.parTime, stage.title)
            XCTAssertTrue((70...260).contains(stage.solution.length), stage.title)
        }
    }

    func testStageIdentitiesAndSpatialBoundsAreValid() {
        XCTAssertEqual(Stage.all.map(\.id), Array(0..<24))
        XCTAssertEqual(Set(Stage.all.map(\.title)).count, 24)
        for stage in Stage.all {
            for point in [stage.start, stage.dock] + stage.sparks {
                XCTAssertTrue((6...354).contains(point.x), stage.title)
                XCTAssertTrue((6...514).contains(point.y), stage.title)
                XCTAssertTrue(point.isFinite)
            }
            XCTAssertEqual(stage.sparks.count, 3)
            XCTAssertGreaterThan(stage.start.distance(to: stage.dock), 180)
        }
    }

    func testPreviewMatchesEverySixPhysicsStepsAndTerminalPosition() {
        for stage in Stage.all {
            let points = Engine.preview(stage: stage, velocity: stage.solution)
            var live = Engine(stage: stage, velocity: stage.solution)
            var expected = [stage.start]
            for index in 1...1_500 {
                live.step()
                if index.isMultiple(of: 6) || live.status != .flying { expected.append(live.position) }
                if live.status != .flying { break }
            }
            XCTAssertEqual(points, expected, stage.title)
            XCTAssertEqual(points.last, live.position, stage.title)
        }
    }

    func testRepeatedLaunchesHaveIdenticalStateAtEveryStep() {
        for stage in Stage.all {
            var first = Engine(stage: stage, velocity: stage.solution)
            var second = Engine(stage: stage, velocity: stage.solution)
            for _ in 0..<500 {
                first.step(); second.step()
                XCTAssertEqual(first.state, second.state)
            }
        }
    }

    func testVacuumMaintainsVelocityAndFixedStep() {
        var engine = Engine(stage: stage(), velocity: Vec(60, -120))
        for _ in 0..<120 { engine.step() }
        XCTAssertEqual(engine.position.x, 110, accuracy: 0.000_001)
        XCTAssertEqual(engine.position.y, 280, accuracy: 0.000_001)
        XCTAssertEqual(engine.velocity, Vec(60, -120))
        XCTAssertEqual(engine.elapsed, 1, accuracy: 0.000_001)
    }

    func testGravityAttractsTowardCore() {
        let well = GravityWell(center: Vec(250, 400), strength: 200_000)
        var engine = Engine(stage: stage(wells: [well]), velocity: .zero)
        engine.step()
        XCTAssertGreaterThan(engine.velocity.x, 0)
        XCTAssertEqual(engine.velocity.y, 0, accuracy: 0.000_001)
    }

    func testShiftingGravityIsDeterministicAndActuallyMoves() {
        let well = GravityWell(center: Vec(180, 240), strength: 1, orbit: Vec(14, 9), phase: 1)
        XCTAssertEqual(well.position(at: 3.2), well.position(at: 3.2))
        XCTAssertNotEqual(well.position(at: 0), well.position(at: 3.2))
    }

    func testSparksAreOptionalToDockAndEarnFirstMedal() {
        let test = stage(start: Vec(50, 300), dock: Vec(250, 300), sparks: [Vec(160, 80)])
        let engine = finish(Engine(stage: test, velocity: Vec(150, 0)))
        XCTAssertEqual(engine.status, .docked)
        XCTAssertEqual(engine.medal, 1)
        XCTAssertTrue(engine.collected.isEmpty)
    }

    func testAllSparksWithoutParStillEarnSecondMedal() {
        let test = stage(start: Vec(50, 300), dock: Vec(250, 300), sparks: [Vec(150, 300)], par: 0.1)
        let engine = finish(Engine(stage: test, velocity: Vec(100, 0)))
        XCTAssertEqual(engine.status, .docked)
        XCTAssertEqual(engine.medal, 2)
    }

    func testFastFlightCannotTunnelThroughDock() {
        let test = stage(start: Vec(20, 300), dock: Vec(200, 300), dockRadius: 12)
        var engine = Engine(stage: test, velocity: Vec(48_000, 0))
        engine.step()
        XCTAssertEqual(engine.status, .docked)
        XCTAssertEqual(engine.position.x, 188, accuracy: 0.000_001)
    }

    func testFastFlightCannotTunnelThroughSpark() {
        let test = stage(start: Vec(20, 300), dock: Vec(300, 300), sparks: [Vec(160, 300)])
        var engine = Engine(stage: test, velocity: Vec(38_400, 0))
        engine.step()
        XCTAssertEqual(engine.collected, [0])
        XCTAssertEqual(engine.status, .docked)
    }

    func testCoreBeforeDockEndsFlightBeforeCollectingSparkBehindIt() {
        let test = stage(start: Vec(20, 300), dock: Vec(300, 300),
                         wells: [GravityWell(center: Vec(140, 300), strength: 0, radius: 18)],
                         sparks: [Vec(240, 300)])
        var engine = Engine(stage: test, velocity: Vec(38_400, 0))
        engine.step()
        XCTAssertEqual(engine.status, .lost)
        XCTAssertEqual(engine.position.x, 118, accuracy: 0.000_001)
        XCTAssertTrue(engine.collected.isEmpty)
        XCTAssertEqual(engine.medal, 0)
    }

    func testBoundaryEndsFlightAtBoundary() {
        var engine = Engine(stage: stage(), velocity: Vec(-20_000, 0))
        engine.step()
        XCTAssertEqual(engine.status, .lost)
        XCTAssertEqual(engine.position.x, 6, accuracy: 0.000_001)
    }

    func testMotionlessFlightExpires() {
        let engine = finish(Engine(stage: stage(), velocity: .zero))
        XCTAssertEqual(engine.status, .lost)
        XCTAssertEqual(engine.elapsed, Engine.maximumFlightTime, accuracy: 0.000_000_001)
    }

    func testDockJustBeforeMaximumFlightTimeStillSucceeds() {
        let test = stage(dock: Vec(200, 300), dockRadius: 22)
        let saved = FlightState(position: Vec(177.97, 300), velocity: Vec(120, 0),
                                elapsed: Engine.maximumFlightTime - 0.0005)
        var engine = Engine(stage: test, state: saved)
        engine.step()
        XCTAssertEqual(engine.status, .docked)
        XCTAssertEqual(engine.position.x, 178, accuracy: 0.000_000_001)
        XCTAssertEqual(engine.elapsed, Engine.maximumFlightTime - 0.00025, accuracy: 0.000_000_001)
    }

    func testDockAfterMaximumFlightTimeCannotExtendFlight() {
        let test = stage(dock: Vec(200, 300), dockRadius: 22)
        let saved = FlightState(position: Vec(177.88, 300), velocity: Vec(120, 0),
                                elapsed: Engine.maximumFlightTime - 0.0005)
        var engine = Engine(stage: test, state: saved)
        engine.step()
        XCTAssertEqual(engine.status, .lost)
        XCTAssertEqual(engine.position.x, 177.94, accuracy: 0.000_000_001)
        XCTAssertEqual(engine.elapsed, Engine.maximumFlightTime, accuracy: 0.000_000_001)
    }

    func testFinalStepCollectsOnlySparksReachedBeforeMaximumFlightTime() {
        let test = stage(sparks: [Vec(100, 300), Vec(100.09, 300)])
        let saved = FlightState(position: Vec(86.97, 300), velocity: Vec(120, 0),
                                elapsed: Engine.maximumFlightTime - 0.0005)
        var engine = Engine(stage: test, state: saved)
        engine.step()
        XCTAssertEqual(engine.status, .lost)
        XCTAssertEqual(engine.collected, [0])
        XCTAssertEqual(engine.position.x, 87.03, accuracy: 0.000_000_001)
        XCTAssertEqual(engine.elapsed, Engine.maximumFlightTime, accuracy: 0.000_000_001)
    }

    func testTerminalStateDoesNotKeepMoving() {
        var engine = finish(Engine(stage: Stage.all[0], velocity: Stage.all[0].solution))
        let terminal = engine.state
        for _ in 0..<1_000 { engine.step() }
        XCTAssertEqual(engine.state, terminal)
    }

    func testSnapshotRoundTripResumesExactFlight() throws {
        for stage in Stage.all {
            var uninterrupted = Engine(stage: stage, velocity: stage.solution)
            for _ in 0..<150 { uninterrupted.step() }
            let data = try JSONEncoder().encode(uninterrupted.state)
            let decoded = try JSONDecoder().decode(FlightState.self, from: data)
            var resumed = Engine(stage: stage, state: decoded)
            for _ in 0..<500 {
                uninterrupted.step(); resumed.step()
                XCTAssertEqual(uninterrupted.state, resumed.state, stage.title)
            }
        }
    }

    func testSnapshotDiscardsOutOfRangeSparkIndices() {
        let test = Stage.all[0]
        let saved = FlightState(position: test.start, velocity: test.solution, collected: [-1, 0, 999])
        let engine = Engine(stage: test, state: saved)
        XCTAssertEqual(engine.collected, [0])
    }

    func testInvalidSnapshotFailsClosedWithoutNaNFlight() {
        let test = Stage.all[0]
        let saved = FlightState(position: Vec(.nan, 300), velocity: .zero)
        let engine = Engine(stage: test, state: saved)
        XCTAssertEqual(engine.status, .lost)
        XCTAssertEqual(engine.position, test.start)
    }

    func testZeroLengthSegmentCollectsInitialSpark() {
        let test = stage(start: Vec(50, 400), sparks: [Vec(50, 400)])
        var engine = Engine(stage: test, velocity: .zero)
        engine.step()
        XCTAssertEqual(engine.collected, [0])
    }
}
