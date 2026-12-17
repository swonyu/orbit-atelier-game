package com.salehalayed.orbitatelier;

import static com.salehalayed.orbitatelier.OrbitCore.*;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Android-free application state. All mutating calls belong on one UI/test thread. */
public final class GameModel {
    public enum Phase { READY, FLYING, PAUSED, WON, LOST }
    public enum Event { NONE, SPARK, DOCK, LOST }
    /** Identity is private to one accepted gesture; stale callbacks cannot own a later gesture. */
    public static final class AimToken { private AimToken() {} }
    public static final class Settings {
        public boolean sound = true, haptics = true, reduceMotion = false, highContrast = false;
        public Settings copy() {
            Settings copy = new Settings();
            copy.sound = sound; copy.haptics = haptics; copy.reduceMotion = reduceMotion; copy.highContrast = highContrast;
            return copy;
        }
    }
    /** Detached save payload, safe to hand to a serial background writer. */
    public static final class Snapshot {
        public int stageIndex;
        public int[] medals = new int[24];
        public Phase phase = Phase.READY;
        public FlightState flight;
        public List<Vec> trail = new ArrayList<>();
        public double angle = -75.3026807205, power = 126.126920808;
        public int attempts;
        public boolean guided, onboarded;
        public Settings settings = new Settings();
    }

    public int stageIndex;
    public int[] medals = new int[24];
    public Phase phase = Phase.READY;
    public Engine engine;
    public final List<Vec> trail = new ArrayList<>();
    public double angle = -75.3026807205, power = 126.126920808;
    public int attempts;
    public boolean guided, onboarded;
    public Settings settings = new Settings();
    public Prediction prediction;
    private int ticks;
    private AimToken activeAim;
    private boolean dragArmed;

    public GameModel() { refreshPrediction(); }
    public GameModel(Snapshot saved) {
        if (saved != null) {
            SaveCodec.validate(saved);
            stageIndex = saved.stageIndex; medals = Arrays.copyOf(saved.medals, saved.medals.length);
            angle = saved.angle; power = saved.power; attempts = saved.attempts;
            guided = saved.guided; onboarded = saved.onboarded; settings = saved.settings.copy();
            phase = saved.phase;
            if (saved.flight != null) engine = new Engine(stage(), saved.flight);
            trail.addAll(saved.trail);
            // An interrupted or terminated flight always waits for explicit Resume.
            if (phase == Phase.FLYING) phase = Phase.PAUSED;
        }
        refreshPrediction();
    }
    public Stage stage() { return Stages.ALL.get(stageIndex); }
    public int completed() { int count = 0; for (int medal : medals) if (medal > 0) count++; return count; }
    public int totalMedals() { int total = 0; for (int medal : medals) total += medal; return total; }
    public int unlocked() {
        int last = -1;
        for (int i = 0; i < medals.length; i++) if (medals[i] > 0) last = i;
        return Math.min(Stages.ALL.size() - 1, last + 1);
    }
    public boolean canAim() { return phase == Phase.READY; }
    public Vec velocity() {
        return new Vec(Math.cos(angle * Math.PI / 180) * power, Math.sin(angle * Math.PI / 180) * power);
    }
    private void refreshPrediction() { prediction = OrbitCore.predict(stage(), velocity()); }
    public void setAngle(double value) {
        if (!canAim() || !Double.isFinite(value)) return;
        cancelAim(); angle = Math.max(-180, Math.min(180, value)); guided = false; refreshPrediction();
    }
    public void setPower(double value) {
        if (!canAim() || !Double.isFinite(value)) return;
        cancelAim(); power = Math.max(70, Math.min(260, value)); guided = false; refreshPrediction();
    }
    public AimToken beginAim(Vec from) {
        if (!canAim() || activeAim != null || from == null || !from.finite() || from.distance(stage().start) >= 65) return null;
        activeAim = new AimToken(); dragArmed = false; return activeAim;
    }
    public void updateAim(AimToken token, Vec point) {
        if (token == null || token != activeAim) return;
        if (!canAim() || point == null || !point.finite()) { cancelAim(token); return; }
        Vec delta = stage().start.minus(point);
        double distance = delta.length();
        if (!Double.isFinite(distance)) { cancelAim(token); return; }
        if (distance <= 8) { dragArmed = false; return; }
        angle = Math.atan2(delta.y, delta.x) * 180 / Math.PI;
        power = Math.max(70, Math.min(260, distance * 2.2));
        guided = false; dragArmed = true; refreshPrediction();
    }
    public void endAim(AimToken token, Vec point) {
        if (token == null || token != activeAim) return;
        updateAim(token, point);
        if (token == activeAim && dragArmed) launch();
        cancelAim(token);
    }
    public void cancelAim(AimToken token) { if (token != null && token == activeAim) cancelAim(); }
    public void cancelAim() { activeAim = null; dragArmed = false; }
    public void guide() {
        if (!canAim()) return;
        cancelAim(); angle = Math.atan2(stage().solution.y, stage().solution.x) * 180 / Math.PI;
        power = stage().solution.length(); guided = true; refreshPrediction();
    }
    public void launch() {
        if (!canAim()) return;
        cancelAim(); engine = new Engine(stage(), velocity()); trail.clear(); trail.add(stage().start);
        phase = Phase.FLYING; if (attempts < Integer.MAX_VALUE) attempts++; ticks = 0;
    }
    /** Two exact 120 Hz steps per 60 Hz simulation tick, independent of draw frequency. */
    public Event tick() {
        if (phase != Phase.FLYING || engine == null) return Event.NONE;
        int previous = engine.state.collected.size();
        engine.step(); engine.step(); ticks++;
        if (ticks % 3 == 0) trail.add(engine.state.position);
        if (trail.size() > 600) trail.subList(0, trail.size() - 600).clear();
        if (engine.state.status == Status.DOCKED) {
            medals[stageIndex] = Math.max(medals[stageIndex], engine.medal());
            phase = Phase.WON; return Event.DOCK;
        }
        if (engine.state.status == Status.LOST) { phase = Phase.LOST; return Event.LOST; }
        return engine.state.collected.size() > previous ? Event.SPARK : Event.NONE;
    }
    public void pause() { cancelAim(); if (phase == Phase.FLYING) phase = Phase.PAUSED; }
    public void resume() {
        cancelAim();
        if (phase == Phase.PAUSED && engine != null && engine.state.status == Status.FLYING) phase = Phase.FLYING;
    }
    public void retry() {
        cancelAim(); engine = null; trail.clear(); phase = Phase.READY; ticks = 0; refreshPrediction();
    }
    public void selectStage(int index) {
        if (index < 0 || index >= Stages.ALL.size() || index > unlocked()) return;
        cancelAim(); stageIndex = index; engine = null; trail.clear(); attempts = 0; phase = Phase.READY;
        // Each stage begins with a useful but non-guided direction; the guide remains optional.
        angle = Math.atan2(stage().dock.y - stage().start.y, stage().dock.x - stage().start.x) * 180 / Math.PI;
        power = stage().solution.length(); guided = false; ticks = 0; refreshPrediction();
    }
    public void next() { if (phase == Phase.WON && stageIndex + 1 < Stages.ALL.size()) selectStage(stageIndex + 1); }
    public void resetProgress() {
        medals = new int[24]; stageIndex = 0; attempts = 0; guided = false;
        engine = null; trail.clear(); phase = Phase.READY; cancelAim(); ticks = 0;
        angle = Math.atan2(stage().dock.y - stage().start.y, stage().dock.x - stage().start.x) * 180 / Math.PI;
        power = stage().solution.length(); refreshPrediction();
    }
    public Snapshot snapshot() {
        Snapshot saved = new Snapshot();
        saved.stageIndex = stageIndex; saved.medals = Arrays.copyOf(medals, medals.length);
        saved.phase = phase; saved.flight = engine == null ? null : engine.state.copy();
        saved.trail = new ArrayList<>(trail); saved.angle = angle; saved.power = power; saved.attempts = attempts;
        saved.guided = guided; saved.onboarded = onboarded; saved.settings = settings.copy();
        return saved;
    }
}
