#!/bin/bash
# Standalone, optimized benchmark of the unchanged OrbitCore source.
# Usage: bash run-orbit-core-benchmark.sh PROJECT_DIRECTORY OUTPUT_JSON [MEASURED_PASSES=200] [WARMUP_PASSES=10]
# Run only when the project owner's shared Mac build lock is held. This script
# deliberately does not acquire/release that lock or use Xcode/simulators/signing.
set -euo pipefail

if [[ $# -lt 2 || $# -gt 4 ]]; then
    printf '%s\n' 'Usage: bash run-orbit-core-benchmark.sh PROJECT_DIRECTORY OUTPUT_JSON [MEASURED_PASSES=200] [WARMUP_PASSES=10]' >&2
    exit 2
fi

project_directory="$(cd "$1" && pwd -P)"
output_argument="$2"
measured_passes="${3:-200}"
warmup_passes="${4:-10}"
if [[ ! "$measured_passes" =~ ^[0-9]+$ || ! "$warmup_passes" =~ ^[0-9]+$ ]]; then
    printf '%s\n' 'Pass counts must be nonnegative integers; measured passes must be at least 1.' >&2
    exit 2
fi
if [[ ! -f "$project_directory/Core/OrbitCore.swift" ]]; then
    printf '%s\n' 'Core/OrbitCore.swift was not found in the supplied project.' >&2
    exit 2
fi
if [[ -e "$output_argument" ]]; then
    printf '%s\n' 'The output file already exists; choose a new evidence path.' >&2
    exit 2
fi

benchmark_directory="$(mktemp -d "${TMPDIR:-/tmp}/orbitatelier-core-benchmark.XXXXXX")"
trap 'rm -rf "$benchmark_directory"' EXIT
mkdir "$benchmark_directory/ModuleCache"
export CLANG_MODULE_CACHE_PATH="$benchmark_directory/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$benchmark_directory/ModuleCache"
cp "$project_directory/Core/OrbitCore.swift" "$benchmark_directory/OrbitCore.swift"

export ORBIT_BENCHMARK_CORE_PATH="$project_directory/Core/OrbitCore.swift"
export ORBIT_BENCHMARK_CORE_SHA256="$(shasum -a 256 "$benchmark_directory/OrbitCore.swift" | awk '{print $1}')"
export ORBIT_BENCHMARK_SCRIPT_SHA256="$(shasum -a 256 "$0" | awk '{print $1}')"
export ORBIT_BENCHMARK_SWIFT_VERSION="$(xcrun swiftc --version)"
export ORBIT_BENCHMARK_CPU="$(/usr/sbin/sysctl -n machdep.cpu.brand_string 2>/dev/null || printf 'unavailable')"
export ORBIT_BENCHMARK_ARCH="$(uname -m)"

cat > "$benchmark_directory/main.swift" <<'SWIFT'
import Foundation
import Dispatch
import Darwin

struct BenchmarkFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func require(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    if !condition { throw BenchmarkFailure(message()) }
}

struct SimulationResult {
    let state: FlightState
    let steps: Int
    let medal: Int
}

struct Reference {
    let result: SimulationResult
    let points: [Vec]
}

// These non-inlined calls return observable values that are fully validated and
// hashed after the clock stops. Neither loop is an unused synthetic workload.
@inline(never)
func simulate(_ stage: Stage, limit: Int) -> SimulationResult {
    var engine = Engine(stage: stage, velocity: stage.solution)
    var steps = 0
    while engine.status == .flying && steps < limit {
        engine.step()
        steps += 1
    }
    return SimulationResult(state: engine.state, steps: steps, medal: engine.medal)
}

@inline(never)
func preview(_ stage: Stage) -> [Vec] {
    Engine.preview(stage: stage, velocity: stage.solution)
}

func reference(_ stage: Stage, limit: Int) throws -> Reference {
    var engine = Engine(stage: stage, velocity: stage.solution)
    var steps = 0
    var points = [stage.start]
    while engine.status == .flying && steps < limit {
        engine.step()
        steps += 1
        if steps.isMultiple(of: 6) || engine.status != .flying {
            points.append(engine.position)
        }
    }
    try require(engine.status == .docked, "Stage \(stage.id + 1) did not dock.")
    try require(stage.sparks.count == 3 && engine.collected == Set(stage.sparks.indices),
                "Stage \(stage.id + 1) did not collect all three sparks.")
    try require(engine.medal == 3 && engine.elapsed <= stage.parTime,
                "Stage \(stage.id + 1) did not earn three medals within par.")
    try require(engine.position.isFinite && engine.velocity.isFinite && engine.elapsed.isFinite,
                "Stage \(stage.id + 1) produced a nonfinite final state.")
    return Reference(result: SimulationResult(state: engine.state, steps: steps, medal: engine.medal),
                     points: points)
}

// FNV-1a over explicitly ordered little-endian UInt64 words. Swift's randomized
// Hasher and Set iteration order are deliberately excluded. Float bit patterns
// make this repeatable on the same source/compiler/platform, not a cross-CPU ABI.
struct StableChecksum {
    private var value: UInt64 = 14_695_981_039_346_656_037
    mutating func mix(_ word: UInt64) {
        var remaining = word
        for _ in 0..<8 {
            value = (value ^ (remaining & 255)) &* 1_099_511_628_211
            remaining >>= 8
        }
    }
    mutating func mix(_ point: Vec) {
        mix(point.x.bitPattern)
        mix(point.y.bitPattern)
    }
    mutating func mix(stageID: Int, result: SimulationResult) {
        mix(UInt64(stageID))
        mix(result.state.position)
        mix(result.state.velocity)
        mix(result.state.elapsed.bitPattern)
        switch result.state.status {
        case .flying: mix(1)
        case .docked: mix(2)
        case .lost: mix(3)
        }
        mix(UInt64(result.steps))
        mix(UInt64(result.medal))
        mix(UInt64(result.state.collected.count))
        for index in result.state.collected.sorted() { mix(UInt64(index)) }
    }
    mutating func mix(stageID: Int, points: [Vec]) {
        mix(UInt64(stageID))
        mix(UInt64(points.count))
        for point in points { mix(point) }
    }
    var hex: String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }
}

func measureSimulation(_ stage: Stage, expected: Reference, limit: Int,
                       checksum: inout StableChecksum) throws -> UInt64 {
    let start = DispatchTime.now().uptimeNanoseconds
    let actual = simulate(stage, limit: limit)
    let duration = DispatchTime.now().uptimeNanoseconds - start
    try require(actual.state == expected.result.state && actual.steps == expected.result.steps &&
                actual.medal == expected.result.medal,
                "Simulation was not deterministic for stage \(stage.id + 1).")
    checksum.mix(stageID: stage.id, result: actual)
    return duration
}

func measurePreview(_ stage: Stage, expected: Reference,
                    checksum: inout StableChecksum) throws -> UInt64 {
    let start = DispatchTime.now().uptimeNanoseconds
    let actual = preview(stage)
    let duration = DispatchTime.now().uptimeNanoseconds - start
    try require(actual == expected.points,
                "Preview did not match live sampled positions for stage \(stage.id + 1).")
    checksum.mix(stageID: stage.id, points: actual)
    return duration
}

func statistics(_ durations: [UInt64]) -> [String: Any] {
    let sorted = durations.sorted()
    let count = sorted.count
    let medianNanoseconds = count.isMultiple(of: 2)
        ? (Double(sorted[count / 2 - 1]) + Double(sorted[count / 2])) / 2
        : Double(sorted[count / 2])
    let p95Index = max(0, Int(ceil(Double(count) * 0.95)) - 1)
    return [
        "sample_count": count,
        "minimum_us": Double(sorted[0]) / 1_000,
        "median_us": medianNanoseconds / 1_000,
        "p95_us": Double(sorted[p95Index]) / 1_000,
        "mean_us": durations.reduce(0.0) { $0 + Double($1) } / Double(count) / 1_000,
        "maximum_us": Double(sorted[count - 1]) / 1_000,
    ]
}

do {
    let arguments = CommandLine.arguments
    guard arguments.count == 3, let measuredPasses = Int(arguments[1]),
          let warmupPasses = Int(arguments[2]), (1...10_000).contains(measuredPasses),
          (0...1_000).contains(warmupPasses) else {
        throw BenchmarkFailure("Expected measured passes in 1...10000 and warmup passes in 0...1000.")
    }
    let stages = Stage.all
    try require(stages.count == 24 && stages.map(\.id) == Array(0..<24),
                "Expected the 24 authored stages with IDs 0...23.")
    let limit = Int(ceil(Engine.maximumFlightTime / Engine.timestep)) + 2
    let expected = try stages.map { try reference($0, limit: limit) }
    let stepsPerPass = expected.reduce(0) { $0 + $1.result.steps }
    let pointsPerPass = expected.reduce(0) { $0 + $1.points.count }
    var simulationDurations = Array(repeating: [UInt64](), count: stages.count)
    var previewDurations = Array(repeating: [UInt64](), count: stages.count)
    var simulationChecksum = StableChecksum()
    var previewChecksum = StableChecksum()
    var referenceChecksum = StableChecksum()
    for index in stages.indices {
        simulationDurations[index].reserveCapacity(measuredPasses)
        previewDurations[index].reserveCapacity(measuredPasses)
        referenceChecksum.mix(stageID: stages[index].id, result: expected[index].result)
        referenceChecksum.mix(stageID: stages[index].id, points: expected[index].points)
    }

    let startUTC = ISO8601DateFormatter().string(from: Date())
    let workloadStart = DispatchTime.now().uptimeNanoseconds
    for pass in 0..<(warmupPasses + measuredPasses) {
        let isMeasured = pass >= warmupPasses
        let round = isMeasured ? pass - warmupPasses : pass
        // Rotate the first stage, and alternate which workload runs first.
        // Every pass still visits each authored stage exactly once per workload.
        for offset in stages.indices {
            let index = (round * 7 + offset) % stages.count
            let simulationDuration: UInt64
            let previewDuration: UInt64
            if round.isMultiple(of: 2) {
                simulationDuration = try measureSimulation(stages[index], expected: expected[index],
                    limit: limit, checksum: &simulationChecksum)
                previewDuration = try measurePreview(stages[index], expected: expected[index],
                    checksum: &previewChecksum)
            } else {
                previewDuration = try measurePreview(stages[index], expected: expected[index],
                    checksum: &previewChecksum)
                simulationDuration = try measureSimulation(stages[index], expected: expected[index],
                    limit: limit, checksum: &simulationChecksum)
            }
            if isMeasured {
                simulationDurations[index].append(simulationDuration)
                previewDurations[index].append(previewDuration)
            }
        }
    }
    let workloadElapsed = DispatchTime.now().uptimeNanoseconds - workloadStart
    let environment = ProcessInfo.processInfo.environment
    var stageRows: [[String: Any]] = []
    for index in stages.indices {
        let stage = stages[index]
        stageRows.append([
            "stage_id": stage.id,
            "stage_number": stage.id + 1,
            "title": stage.title,
            "chapter": stage.chapter,
            "well_count": stage.wells.count,
            "moving_well_count": stage.wells.filter { $0.orbit != .zero }.count,
            "solution_velocity": [stage.solution.x, stage.solution.y],
            "reference_physics_steps": expected[index].result.steps,
            "reference_flight_seconds": expected[index].result.state.elapsed,
            "reference_preview_point_count": expected[index].points.count,
            "simulation": statistics(simulationDurations[index]),
            "preview": statistics(previewDurations[index]),
            "raw_simulation_elapsed_ns": simulationDurations[index],
            "raw_preview_elapsed_ns": previewDurations[index],
        ])
    }
    let output: [String: Any] = [
        "schema_version": 1,
        "benchmark": "Orbit Atelier authored-route Core throughput",
        "started_utc": startUTC,
        "source": [
            "core_path": environment["ORBIT_BENCHMARK_CORE_PATH"] ?? "unknown",
            "core_sha256": environment["ORBIT_BENCHMARK_CORE_SHA256"] ?? "unknown",
            "benchmark_script_sha256": environment["ORBIT_BENCHMARK_SCRIPT_SHA256"] ?? "unknown",
            "compiler": environment["ORBIT_BENCHMARK_SWIFT_VERSION"] ?? "unknown",
            "compiler_flags": ["-O", "-whole-module-optimization"],
        ],
        "host": [
            "os": ProcessInfo.processInfo.operatingSystemVersionString,
            "cpu": environment["ORBIT_BENCHMARK_CPU"] ?? "unknown",
            "architecture": environment["ORBIT_BENCHMARK_ARCH"] ?? "unknown",
            "logical_processors": ProcessInfo.processInfo.activeProcessorCount,
            "physical_memory_bytes": ProcessInfo.processInfo.physicalMemory,
        ],
        "configuration": [
            "stage_count": stages.count,
            "physics_timestep_seconds": Engine.timestep,
            "maximum_flight_seconds": Engine.maximumFlightTime,
            "reference_simulation_calls": stages.count,
            "reference_simulation_steps": stepsPerPass,
            "warmup_passes": warmupPasses,
            "measured_passes": measuredPasses,
            "warmup_calls_per_workload": warmupPasses * stages.count,
            "measured_calls_per_workload": measuredPasses * stages.count,
            "total_calls_per_workload_excluding_reference": (warmupPasses + measuredPasses) * stages.count,
            "measured_simulation_steps": measuredPasses * stepsPerPass,
            "warmup_simulation_steps": warmupPasses * stepsPerPass,
            "measured_preview_points_returned": measuredPasses * pointsPerPass,
            "warmup_preview_points_returned": warmupPasses * pointsPerPass,
        ],
        "measurement": [
            "clock": "DispatchTime.uptimeNanoseconds",
            "reported_unit": "microseconds per full trajectory invocation",
            "median_method": "Middle sample; mean of the two middle samples for even counts.",
            "p95_method": "Nearest rank: sorted[ceil(0.95 * sampleCount) - 1].",
            "pooled_distribution": "Individual invocations, with equal sample counts for each of the 24 authored solutions.",
            "sample_order": "Stages rotate by seven positions per pass; simulation/preview execution order alternates each pass.",
            "timed_scope": "Function entry to returned result, including Core computation and output allocation; excludes subsequent validation, checksums, JSON encoding, and output destruction.",
            "simulation_runner": "Creates a fresh Engine, counts actual steps until terminal state, and returns final state/medal/step count.",
            "wall_seconds_including_warmup_and_validation": Double(workloadElapsed) / 1_000_000_000,
        ],
        "validation": [
            "passed": true,
            "checks": [
                "Each authored solution docks with all three sparks and three medals within par.",
                "Every warmup and measured simulation exactly equals its reference final FlightState, step count, and medal.",
                "Every warmup and measured preview exactly equals the reference's starting point, every sixth live step, and terminal point.",
                "Every output is consumed by a stable checksum after timing; there are no discarded trajectory results.",
            ],
            "reference_checksum_fnv1a64": referenceChecksum.hex,
            "simulation_checksum_fnv1a64_including_warmup": simulationChecksum.hex,
            "preview_checksum_fnv1a64_including_warmup": previewChecksum.hex,
        ],
        "simulation_all_stages": statistics(simulationDurations.flatMap { $0 }),
        "preview_all_stages": statistics(previewDurations.flatMap { $0 }),
        "stages": stageRows,
        "limits": [
            "Optimized native macOS process, not the iPhone app or an iOS device benchmark.",
            "Only the 24 authored successful solutions are measured; misses, collisions, and full-timeout paths are outside this workload.",
            "No SwiftUI/Canvas rendering, touch handling, model updates, persistence, audio, accessibility, display timing, or battery cost is measured.",
            "Host scheduling, clock-call overhead, power state, and thermals are uncontrolled. No overhead is subtracted.",
            "Checksums use floating-point bit patterns and are reproducible within the same source/compiler/platform; they are not a cross-platform determinism guarantee.",
            "These results establish Core throughput for this workload, not a physical-device frame-rate or launch-readiness claim.",
        ],
    ]
    let data = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
} catch {
    FileHandle.standardError.write(Data("Orbit Core benchmark failed: \(error)\n".utf8))
    exit(1)
}
SWIFT

xcrun swiftc -O -whole-module-optimization -module-cache-path "$benchmark_directory/ModuleCache" \
    "$benchmark_directory/OrbitCore.swift" "$benchmark_directory/main.swift" \
    -o "$benchmark_directory/OrbitCoreBenchmark"
"$benchmark_directory/OrbitCoreBenchmark" "$measured_passes" "$warmup_passes" \
    > "$benchmark_directory/result.json"

mkdir -p "$(dirname "$output_argument")"
# noclobber preserves an evidence file that appeared while compilation was running.
(set -o noclobber; cat "$benchmark_directory/result.json" > "$output_argument")
printf 'Core benchmark JSON written to %s\n' "$output_argument" >&2
