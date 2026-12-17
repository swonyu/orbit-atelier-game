import Foundation

/// Compile together with the canonical Core/OrbitCore.swift only in an agreed native build slot.
/// This emits observations from the compiled Swift engine, never synthetic reference results.
@main
enum OrbitTrajectoryReference {
    enum ExportError: Error { case unfinishedStage(Int), unexpectedSparkIndex(Int) }

    static func main() throws {
        print("stage,step,status,x,y,vx,vy,elapsed,sparkMask,medal")
        for stage in Stage.all {
            var engine = Engine(stage: stage, velocity: stage.solution)
            try emit(stage: stage.id, step: 0, engine: engine)
            for step in 1...Int(Engine.maximumFlightTime / Engine.timestep + 2) {
                engine.step()
                if step.isMultiple(of: 6) || engine.status != .flying {
                    try emit(stage: stage.id, step: step, engine: engine)
                }
                if engine.status != .flying { break }
            }
            guard engine.status != .flying else { throw ExportError.unfinishedStage(stage.id) }
        }
    }

    private static func emit(stage: Int, step: Int, engine: Engine) throws {
        var mask: UInt64 = 0
        for index in engine.collected {
            guard (0..<64).contains(index) else { throw ExportError.unexpectedSparkIndex(index) }
            mask |= UInt64(1) << index
        }
        // Double.description uses a locale-independent, round-trip representation.
        let fields = [String(stage), String(step), engine.status.rawValue,
                      String(engine.position.x), String(engine.position.y),
                      String(engine.velocity.x), String(engine.velocity.y),
                      String(engine.elapsed), String(mask), String(engine.medal)]
        print(fields.joined(separator: ","))
    }
}
