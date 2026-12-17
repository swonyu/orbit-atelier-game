package com.salehalayed.orbitatelier;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Direct port of the original authored rules; no Android, clock, network or random dependencies. */
public final class OrbitCore {
    private OrbitCore() {}
    public static final double TIMESTEP = 1.0 / 120.0;
    public static final double MAXIMUM_FLIGHT_TIME = 12.0;
    public static final double CRAFT_RADIUS = 4.0;
    public static final double SPARK_RADIUS = 13.0;

    public static final class Vec {
        public final double x, y;
        public Vec(double x, double y) { this.x = x; this.y = y; }
        public static final Vec ZERO = new Vec(0, 0);
        public double length() { return Math.hypot(x, y); }
        public boolean finite() { return Double.isFinite(x) && Double.isFinite(y); }
        public Vec plus(Vec b) { return new Vec(x + b.x, y + b.y); }
        public Vec minus(Vec b) { return new Vec(x - b.x, y - b.y); }
        public Vec times(double b) { return new Vec(x * b, y * b); }
        public double dot(Vec b) { return x * b.x + y * b.y; }
        public double distance(Vec b) { return minus(b).length(); }
        @Override public boolean equals(Object value) {
            if (!(value instanceof Vec)) return false;
            Vec b = (Vec) value;
            return x == b.x && y == b.y;
        }
        @Override public int hashCode() {
            return 31 * Double.hashCode(x == 0 ? 0 : x) + Double.hashCode(y == 0 ? 0 : y);
        }
        @Override public String toString() { return "(" + x + ", " + y + ")"; }
    }

    public static final class GravityWell {
        public final Vec center, orbit;
        public final double strength, radius, phase;
        public GravityWell(Vec center, double strength, double radius, Vec orbit, double phase) {
            this.center = center; this.strength = strength; this.radius = radius;
            this.orbit = orbit; this.phase = phase;
        }
        public Vec position(double time) {
            return new Vec(center.x + orbit.x * Math.sin(time * 0.65 + phase),
                    center.y + orbit.y * Math.cos(time * 0.65 + phase));
        }
    }

    public static final class Stage {
        public final int id;
        public final String title, chapter, note;
        public final Vec start, dock, solution;
        public final double dockRadius, parTime;
        public final List<GravityWell> wells;
        public final List<Vec> sparks;
        public Stage(int id, String title, String chapter, String note, Vec start, Vec dock,
                     double dockRadius, GravityWell[] wells, Vec[] sparks, double parTime, Vec solution) {
            this.id = id; this.title = title; this.chapter = chapter; this.note = note;
            this.start = start; this.dock = dock; this.dockRadius = dockRadius;
            this.wells = Collections.unmodifiableList(new ArrayList<>(java.util.Arrays.asList(wells)));
            this.sparks = Collections.unmodifiableList(new ArrayList<>(java.util.Arrays.asList(sparks)));
            this.parTime = parTime; this.solution = solution;
        }
    }

    public enum Status { FLYING, DOCKED, LOST }

    public static final class FlightState {
        public Vec position, velocity;
        public double elapsed;
        public final Set<Integer> collected;
        public Status status;
        public FlightState(Vec position, Vec velocity) {
            this(position, velocity, 0, Collections.emptySet(), Status.FLYING);
        }
        public FlightState(Vec position, Vec velocity, double elapsed, Set<Integer> collected, Status status) {
            this.position = position; this.velocity = velocity; this.elapsed = elapsed;
            this.collected = new HashSet<>(collected); this.status = status;
        }
        public FlightState copy() { return new FlightState(position, velocity, elapsed, collected, status); }
        @Override public boolean equals(Object value) {
            if (!(value instanceof FlightState)) return false;
            FlightState b = (FlightState) value;
            return position.equals(b.position) && velocity.equals(b.velocity) && elapsed == b.elapsed
                    && collected.equals(b.collected) && status == b.status;
        }
        @Override public int hashCode() { return java.util.Objects.hash(position, velocity, elapsed, collected, status); }
    }

    public static final class Prediction {
        public final List<Vec> points;
        public final FlightState finalState;
        public final int medal;
        private Prediction(List<Vec> points, FlightState state, int medal) {
            this.points = Collections.unmodifiableList(points); this.finalState = state.copy(); this.medal = medal;
        }
    }

    public static final class Engine {
        public final Stage stage;
        public final FlightState state;
        public Engine(Stage stage, Vec velocity) {
            this.stage = stage; this.state = new FlightState(stage.start, velocity);
        }
        public Engine(Stage stage, FlightState saved) {
            this.stage = stage;
            if (saved != null && saved.position != null && saved.velocity != null && saved.status != null
                    && saved.position.finite() && saved.velocity.finite() && Double.isFinite(saved.elapsed)
                    && saved.elapsed >= 0 && saved.elapsed <= MAXIMUM_FLIGHT_TIME) {
                state = saved.copy();
                state.collected.removeIf(index -> index == null || index < 0 || index >= stage.sparks.size());
            } else {
                state = new FlightState(stage.start, Vec.ZERO, 0, Collections.emptySet(), Status.LOST);
            }
        }
        public int medal() {
            if (state.status != Status.DOCKED) return 0;
            if (state.collected.size() != stage.sparks.size()) return 1;
            return state.elapsed <= stage.parTime ? 3 : 2;
        }
        public void step() {
            if (state.status != Status.FLYING) return;
            if (!state.position.finite() || !state.velocity.finite() || !Double.isFinite(state.elapsed)
                    || state.elapsed >= MAXIMUM_FLIGHT_TIME) { state.status = Status.LOST; return; }
            double dt = Math.min(TIMESTEP, MAXIMUM_FLIGHT_TIME - state.elapsed);
            Vec previous = state.position;
            Vec acceleration = Vec.ZERO;
            for (GravityWell well : stage.wells) {
                Vec delta = well.position(state.elapsed).minus(state.position);
                double distanceSquared = Math.max(delta.dot(delta), 42.0 * 42.0);
                acceleration = acceleration.plus(delta.times(well.strength / Math.pow(distanceSquared, 1.5)));
            }
            state.velocity = state.velocity.plus(acceleration.times(dt));
            Vec next = previous.plus(state.velocity.times(dt));
            double endFraction = 1.0;
            Status ending = Status.FLYING;
            Double dockContact = circleContact(previous, next, stage.dock, stage.dockRadius);
            if (dockContact != null) { endFraction = dockContact; ending = Status.DOCKED; }
            for (GravityWell well : stage.wells) {
                Vec from = previous.minus(well.position(state.elapsed));
                Vec to = next.minus(well.position(state.elapsed + dt));
                Double contact = circleContact(from, to, Vec.ZERO, well.radius + CRAFT_RADIUS);
                if (contact != null && contact <= endFraction) { endFraction = contact; ending = Status.LOST; }
            }
            Double boundary = boundaryContact(previous, next);
            if (boundary != null && boundary <= endFraction) { endFraction = boundary; ending = Status.LOST; }
            Vec finalPosition = previous.plus(next.minus(previous).times(endFraction));
            for (int index = 0; index < stage.sparks.size(); index++) {
                if (!state.collected.contains(index)
                        && circleContact(previous, finalPosition, stage.sparks.get(index), SPARK_RADIUS) != null) {
                    state.collected.add(index);
                }
            }
            state.position = finalPosition;
            state.elapsed += dt * endFraction;
            state.status = ending;
            if (state.elapsed >= MAXIMUM_FLIGHT_TIME && state.status == Status.FLYING) state.status = Status.LOST;
        }
    }

    /** One traversal supplies both the visual preview and spoken terminal prediction. */
    public static Prediction predict(Stage stage, Vec velocity) {
        Engine engine = new Engine(stage, velocity);
        List<Vec> points = new ArrayList<>();
        points.add(stage.start);
        int limit = (int) (MAXIMUM_FLIGHT_TIME / TIMESTEP + 2);
        for (int index = 1; index <= limit; index++) {
            engine.step();
            if (index % 6 == 0 || engine.state.status != Status.FLYING) points.add(engine.state.position);
            if (engine.state.status != Status.FLYING) break;
        }
        return new Prediction(points, engine.state, engine.medal());
    }

    private static Double circleContact(Vec a, Vec b, Vec center, double radius) {
        Vec offset = a.minus(center);
        double c = offset.dot(offset) - radius * radius;
        if (c <= 0) return 0.0;
        Vec direction = b.minus(a);
        double aa = direction.dot(direction);
        if (!(aa > 1e-18)) return null;
        double bb = 2 * offset.dot(direction);
        double discriminant = bb * bb - 4 * aa * c;
        if (!(discriminant >= 0)) return null;
        double hit = (-bb - Math.sqrt(discriminant)) / (2 * aa);
        return hit >= 0 && hit <= 1 ? hit : null;
    }
    private static Double boundaryContact(Vec a, Vec b) {
        if (a.x < 6 || a.x > 354 || a.y < 6 || a.y > 514) return 0.0;
        Double value = null;
        if (b.x < 6) value = (6 - a.x) / (b.x - a.x);
        if (b.x > 354) value = minimum(value, (354 - a.x) / (b.x - a.x));
        if (b.y < 6) value = minimum(value, (6 - a.y) / (b.y - a.y));
        if (b.y > 514) value = minimum(value, (514 - a.y) / (b.y - a.y));
        return value;
    }
    private static double minimum(Double a, double b) { return a == null ? b : Math.min(a, b); }
}
