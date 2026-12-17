package com.salehalayed.orbitatelier;

import static com.salehalayed.orbitatelier.OrbitCore.*;
import java.util.Locale;

/** Emits authored-route reference samples. A runner must attach actual compiler/source/CSV hashes. */
public final class TrajectoryExport {
    private TrajectoryExport() {}
    public static void main(String[] args) {
        if (args.length != 0) throw new IllegalArgumentException("TrajectoryExport takes no arguments; capture stdout as CSV.");
        System.out.println("stage,step,status,x,y,vx,vy,elapsed,sparkMask,medal");
        for (Stage stage : Stages.ALL) {
            Engine engine = new Engine(stage, stage.solution);
            emit(stage.id, 0, engine);
            int step = 0;
            while (engine.state.status == Status.FLYING && step < 1500) {
                engine.step(); step++;
                if (step % 6 == 0 || engine.state.status != Status.FLYING) emit(stage.id, step, engine);
            }
            if (engine.state.status != Status.DOCKED || engine.medal() != 3 || engine.state.collected.size() != 3) {
                throw new IllegalStateException("Authored solution failed at stage " + stage.id);
            }
        }
    }
    private static void emit(int stage, int step, Engine engine) {
        FlightState state = engine.state;
        if (!state.position.finite() || !state.velocity.finite() || !Double.isFinite(state.elapsed)) {
            throw new IllegalStateException("Nonfinite trajectory at stage " + stage + ", step " + step);
        }
        int mask = 0; for (int index : state.collected) mask |= 1 << index;
        System.out.println(stage + "," + step + "," + state.status.name().toLowerCase(Locale.ROOT)
                + "," + Double.toString(state.position.x) + "," + Double.toString(state.position.y)
                + "," + Double.toString(state.velocity.x) + "," + Double.toString(state.velocity.y)
                + "," + Double.toString(state.elapsed) + "," + mask + "," + engine.medal());
    }
}
