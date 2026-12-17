package com.salehalayed.orbitatelier;

import static com.salehalayed.orbitatelier.OrbitCore.*;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Executable regression suite with no test framework or network dependency. */
public final class CoreTests {
    private static int passed;
    private interface Check { void run() throws Exception; }
    private static void test(String name, Check check) throws Exception {
        check.run(); passed++; System.out.println("PASS " + name);
    }
    private static void require(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }
    private static void near(double actual, double expected, double tolerance) {
        require(Double.isFinite(actual) && Math.abs(actual - expected) <= tolerance,
                "Expected " + expected + " +/- " + tolerance + ", got " + actual);
    }
    private static Set<Integer> indices(Integer... values) { return new HashSet<>(Arrays.asList(values)); }
    private static Stage stage(Vec start, Vec dock, double radius, GravityWell[] wells, Vec[] sparks, double par) {
        return new Stage(0, "Test", "Test", "", start, dock, radius, wells, sparks, par, new Vec(0, -120));
    }
    private static Stage stage() { return stage(new Vec(50, 400), new Vec(300, 100), 22, new GravityWell[0], new Vec[0], 8); }
    private static Engine finish(Engine engine) {
        for (int i = 0; i < 1500 && engine.state.status == Status.FLYING; i++) engine.step();
        return engine;
    }
    private static void finishModel(GameModel model) {
        for (int i = 0; i < 750 && model.phase == GameModel.Phase.FLYING; i++) model.tick();
    }
    private static void expectRejected(byte[] encoded) throws Exception {
        boolean rejected = false;
        try { SaveCodec.decode(encoded); } catch (java.io.IOException expected) { rejected = true; }
        require(rejected, "Malformed save was accepted");
    }
    private static Path temporary() throws Exception { return Files.createTempDirectory("orbit-android-test-"); }
    private static void removeTemporary(Path directory) throws Exception {
        try (java.util.stream.Stream<Path> paths = Files.walk(directory)) {
            for (Path path : (Iterable<Path>) paths.sorted(java.util.Comparator.reverseOrder())::iterator) Files.delete(path);
        }
    }

    public static void main(String[] args) throws Exception {
        test("rules/all-24-solutions-earn-72-medals", () -> {
            require(Stages.ALL.size() == 24, "stage count"); Set<String> chapters = new HashSet<>();
            for (Stage s : Stages.ALL) {
                chapters.add(s.chapter); Engine e = finish(new Engine(s, s.solution));
                require(e.state.status == Status.DOCKED && e.state.collected.size() == 3 && e.medal() == 3, s.title);
                require(e.state.elapsed <= s.parTime && s.solution.length() >= 70 && s.solution.length() <= 260, s.title);
            }
            require(chapters.size() == 4, "chapter count");
        });
        test("rules/stage-identities-and-bounds", () -> {
            Set<String> titles = new HashSet<>();
            for (int i = 0; i < 24; i++) {
                Stage s = Stages.ALL.get(i); require(s.id == i, "id"); titles.add(s.title);
                List<Vec> points = new ArrayList<>(s.sparks); points.add(s.start); points.add(s.dock);
                for (Vec v : points) require(v.finite() && v.x >= 6 && v.x <= 354 && v.y >= 6 && v.y <= 514, s.title);
                require(s.sparks.size() == 3 && s.start.distance(s.dock) > 180, s.title);
            }
            require(titles.size() == 24, "title uniqueness");
        });
        test("rules/preview-equals-live-every-sixth-step-and-terminal", () -> {
            for (Stage s : Stages.ALL) {
                Prediction prediction = predict(s, s.solution); Engine live = new Engine(s, s.solution);
                List<Vec> expected = new ArrayList<>(); expected.add(s.start);
                for (int i = 1; i <= 1500; i++) {
                    live.step(); if (i % 6 == 0 || live.state.status != Status.FLYING) expected.add(live.state.position);
                    if (live.state.status != Status.FLYING) break;
                }
                require(prediction.points.equals(expected) && prediction.finalState.equals(live.state), s.title);
            }
        });
        test("rules/repeat-identical-every-step", () -> {
            for (Stage s : Stages.ALL) {
                Engine a = new Engine(s, s.solution), b = new Engine(s, s.solution);
                for (int i = 0; i < 500; i++) { a.step(); b.step(); require(a.state.equals(b.state), s.title); }
            }
        });
        test("rules/vacuum-fixed-timestep", () -> {
            Engine e = new Engine(stage(), new Vec(60, -120)); for (int i = 0; i < 120; i++) e.step();
            near(e.state.position.x, 110, 1e-6); near(e.state.position.y, 280, 1e-6); near(e.state.elapsed, 1, 1e-6);
            require(e.state.velocity.equals(new Vec(60, -120)), "vacuum velocity");
        });
        test("rules/gravity-attracts", () -> {
            GravityWell w = new GravityWell(new Vec(250, 400), 200000, 18, Vec.ZERO, 0);
            Stage s = stage(new Vec(50, 400), new Vec(300, 100), 22, new GravityWell[]{w}, new Vec[0], 8);
            Engine e = new Engine(s, Vec.ZERO); e.step(); require(e.state.velocity.x > 0, "attraction"); near(e.state.velocity.y, 0, 1e-6);
        });
        test("rules/moving-field-phase", () -> {
            GravityWell w = new GravityWell(new Vec(180, 240), 1, 18, new Vec(14, 9), 1);
            require(w.position(3.2).equals(w.position(3.2)) && !w.position(0).equals(w.position(3.2)), "moving field");
        });
        test("rules/sparks-optional-first-medal", () -> {
            Stage s = stage(new Vec(50, 300), new Vec(250, 300), 22, new GravityWell[0], new Vec[]{new Vec(160, 80)}, 8);
            Engine e = finish(new Engine(s, new Vec(150, 0)));
            require(e.state.status == Status.DOCKED && e.medal() == 1 && e.state.collected.isEmpty(), "optional sparks");
        });
        test("rules/all-sparks-after-par-second-medal", () -> {
            Stage s = stage(new Vec(50, 300), new Vec(250, 300), 22, new GravityWell[0], new Vec[]{new Vec(150, 300)}, 0.1);
            Engine e = finish(new Engine(s, new Vec(100, 0))); require(e.state.status == Status.DOCKED && e.medal() == 2, "second medal");
        });
        test("rules/swept-dock", () -> {
            Stage s = stage(new Vec(20, 300), new Vec(200, 300), 12, new GravityWell[0], new Vec[0], 8);
            Engine e = new Engine(s, new Vec(48000, 0)); e.step(); require(e.state.status == Status.DOCKED, "swept dock"); near(e.state.position.x, 188, 1e-6);
        });
        test("rules/swept-spark", () -> {
            Stage s = stage(new Vec(20, 300), new Vec(300, 300), 22, new GravityWell[0], new Vec[]{new Vec(160, 300)}, 8);
            Engine e = new Engine(s, new Vec(38400, 0)); e.step(); require(e.state.status == Status.DOCKED && e.state.collected.equals(indices(0)), "swept spark");
        });
        test("rules/core-before-dock-and-later-spark", () -> {
            Stage s = stage(new Vec(20, 300), new Vec(300, 300), 22,
                    new GravityWell[]{new GravityWell(new Vec(140, 300), 0, 18, Vec.ZERO, 0)}, new Vec[]{new Vec(240, 300)}, 8);
            Engine e = new Engine(s, new Vec(38400, 0)); e.step();
            require(e.state.status == Status.LOST && e.state.collected.isEmpty() && e.medal() == 0, "core occlusion"); near(e.state.position.x, 118, 1e-6);
        });
        test("rules/boundary-contact", () -> {
            Engine e = new Engine(stage(), new Vec(-20000, 0)); e.step(); require(e.state.status == Status.LOST, "boundary"); near(e.state.position.x, 6, 1e-6);
        });
        test("rules/motionless-expires", () -> {
            Engine e = finish(new Engine(stage(), Vec.ZERO)); require(e.state.status == Status.LOST, "timeout"); near(e.state.elapsed, MAXIMUM_FLIGHT_TIME, 1e-9);
        });
        test("rules/dock-before-deadline", () -> {
            Stage s = stage(new Vec(50, 400), new Vec(200, 300), 22, new GravityWell[0], new Vec[0], 8);
            Engine e = new Engine(s, new FlightState(new Vec(177.97, 300), new Vec(120, 0), MAXIMUM_FLIGHT_TIME - 0.0005, indices(), Status.FLYING));
            e.step(); require(e.state.status == Status.DOCKED, "before deadline"); near(e.state.position.x, 178, 1e-9); near(e.state.elapsed, MAXIMUM_FLIGHT_TIME - 0.00025, 1e-9);
        });
        test("rules/dock-after-deadline-excluded", () -> {
            Stage s = stage(new Vec(50, 400), new Vec(200, 300), 22, new GravityWell[0], new Vec[0], 8);
            Engine e = new Engine(s, new FlightState(new Vec(177.88, 300), new Vec(120, 0), MAXIMUM_FLIGHT_TIME - 0.0005, indices(), Status.FLYING));
            e.step(); require(e.state.status == Status.LOST, "after deadline"); near(e.state.position.x, 177.94, 1e-9); near(e.state.elapsed, MAXIMUM_FLIGHT_TIME, 1e-9);
        });
        test("rules/final-step-spark-clipping", () -> {
            Stage s = stage(new Vec(50, 400), new Vec(300, 100), 22, new GravityWell[0], new Vec[]{new Vec(100, 300), new Vec(100.09, 300)}, 8);
            Engine e = new Engine(s, new FlightState(new Vec(86.97, 300), new Vec(120, 0), MAXIMUM_FLIGHT_TIME - 0.0005, indices(), Status.FLYING));
            e.step(); require(e.state.status == Status.LOST && e.state.collected.equals(indices(0)), "spark deadline"); near(e.state.position.x, 87.03, 1e-9);
        });
        test("rules/terminal-state-stable", () -> {
            Stage s = Stages.ALL.get(0); Engine e = finish(new Engine(s, s.solution)); FlightState before = e.state.copy();
            for (int i = 0; i < 1000; i++) e.step(); require(e.state.equals(before), "terminal moved");
        });
        test("rules/snapshot-round-trip-resumes-exact-flight", () -> {
            for (Stage s : Stages.ALL) {
                Engine a = new Engine(s, s.solution); for (int i = 0; i < 150; i++) a.step();
                ByteArrayOutputStream bytes = new ByteArrayOutputStream(); SaveCodec.writeFlight(new DataOutputStream(bytes), a.state);
                Engine b = new Engine(s, SaveCodec.readFlight(new DataInputStream(new ByteArrayInputStream(bytes.toByteArray()))));
                for (int i = 0; i < 500; i++) { a.step(); b.step(); require(a.state.equals(b.state), s.title); }
            }
        });
        test("rules/discards-invalid-spark-indices", () -> {
            Stage s = Stages.ALL.get(0); Engine e = new Engine(s, new FlightState(s.start, s.solution, 0, indices(-1, 0, 999), Status.FLYING));
            require(e.state.collected.equals(indices(0)), "spark indices");
        });
        test("rules/nonfinite-snapshot-fails-closed", () -> {
            Stage s = Stages.ALL.get(0); Engine e = new Engine(s, new FlightState(new Vec(Double.NaN, 300), Vec.ZERO));
            require(e.state.status == Status.LOST && e.state.position.equals(s.start), "nonfinite state");
        });
        test("rules/initial-overlap-spark", () -> {
            Stage s = stage(new Vec(50, 400), new Vec(300, 100), 22, new GravityWell[0], new Vec[]{new Vec(50, 400)}, 8);
            Engine e = new Engine(s, Vec.ZERO); e.step(); require(e.state.collected.equals(indices(0)), "initial overlap");
        });

        test("model/full-campaign-and-relaunch", () -> {
            GameModel m = new GameModel();
            for (int i = 0; i < 24; i++) {
                require(m.stageIndex == i, "stage progression"); m.guide(); m.launch(); finishModel(m);
                require(m.phase == GameModel.Phase.WON && m.medals[i] == 3, "campaign stage " + i);
                m = new GameModel(SaveCodec.decode(SaveCodec.encode(m.snapshot()))); m.next();
            }
            require(m.totalMedals() == 72 && m.completed() == 24 && m.stageIndex == 23, "campaign completion");
        });
        test("model/locked-stage-rejected", () -> { GameModel m = new GameModel(); m.selectStage(23); require(m.stageIndex == 0, "locked selection"); });
        test("model/restored-flight-pauses-without-motion", () -> {
            GameModel m = new GameModel(); m.guide(); m.launch(); for (int i = 0; i < 30; i++) m.tick();
            FlightState before = m.engine.state.copy(); GameModel restored = new GameModel(SaveCodec.decode(SaveCodec.encode(m.snapshot())));
            for (int i = 0; i < 120; i++) restored.tick();
            require(restored.phase == GameModel.Phase.PAUSED && restored.engine.state.equals(before), "restore catch-up");
            restored.resume(); m.tick(); restored.tick(); require(m.engine.state.equals(restored.engine.state), "resumed state");
        });
        test("model/aim-return-to-deadzone-does-not-launch", () -> {
            GameModel m = new GameModel(); Vec start = m.stage().start;
            GameModel.AimToken token = m.beginAim(start); require(token != null, "aim start");
            m.updateAim(token, start.plus(new Vec(40, 40))); m.endAim(token, start); require(m.phase == GameModel.Phase.READY, "deadzone launched");
        });
        test("model/stale-touch-cannot-launch-after-pause", () -> {
            GameModel m = new GameModel(); Vec start = m.stage().start; GameModel.AimToken token = m.beginAim(start);
            m.updateAim(token, start.plus(new Vec(30, 30)));
            m.pause(); m.endAim(token, start.plus(new Vec(40, 40))); require(m.phase == GameModel.Phase.READY, "cancelled aim launched");
        });
        test("model/stale-touch-cannot-update-end-or-cancel-new-gesture", () -> {
            GameModel m = new GameModel(); Vec start = m.stage().start;
            GameModel.AimToken old = m.beginAim(start); m.updateAim(old, start.plus(new Vec(30, 30))); m.pause();
            GameModel.AimToken current = m.beginAim(start); require(current != null && current != old, "new gesture identity");
            Vec newRelease = start.plus(new Vec(-20, 50)); m.updateAim(current, newRelease);
            double angle = m.angle, power = m.power;
            m.updateAim(old, start.plus(new Vec(80, -10))); m.endAim(old, start.plus(new Vec(90, -10))); m.cancelAim(old);
            require(m.phase == GameModel.Phase.READY && m.angle == angle && m.power == power, "old gesture affected replacement");
            m.endAim(current, newRelease); require(m.phase == GameModel.Phase.FLYING && m.attempts == 1, "new gesture was cancelled");
        });
        test("model/distant-touch-is-not-aim", () -> { GameModel m = new GameModel(); require(m.beginAim(m.stage().dock) == null, "distant aim accepted"); });
        test("model/valid-touch-launches", () -> {
            GameModel m = new GameModel(); Vec start = m.stage().start; GameModel.AimToken token = m.beginAim(start); m.endAim(token, start.plus(new Vec(30, 40)));
            require(m.phase == GameModel.Phase.FLYING && m.attempts == 1, "touch launch");
        });
        test("model/guide-overrides-divergent-aim", () -> {
            GameModel m = new GameModel(); m.setAngle(90); m.setPower(260); m.guide();
            require(m.guided && m.prediction.finalState.status == Status.DOCKED && m.prediction.medal == 3, "guide");
            m.launch(); finishModel(m); require(m.phase == GameModel.Phase.WON && m.medals[0] == 3, "guided launch");
        });
        test("model/reset-preserves-settings-and-onboarding", () -> {
            GameModel m = new GameModel(); m.onboarded = true; m.settings.sound = false; m.settings.highContrast = true;
            m.guide(); m.launch(); finishModel(m); m.resetProgress();
            require(m.totalMedals() == 0 && m.stageIndex == 0 && m.phase == GameModel.Phase.READY && m.onboarded && !m.settings.sound && m.settings.highContrast, "reset isolation");
        });
        test("model/retry-retains-aim-and-progress", () -> {
            GameModel m = new GameModel(); m.guide(); m.launch(); finishModel(m); double angle = m.angle, power = m.power; m.retry();
            require(m.totalMedals() == 3 && m.angle == angle && m.power == power && m.phase == GameModel.Phase.READY && m.engine == null, "retry");
        });
        test("model/snapshot-detaches-mutable-state", () -> {
            GameModel m = new GameModel(); GameModel.Snapshot saved = m.snapshot(); m.settings.sound = false; m.medals[0] = 3;
            require(saved.settings.sound && saved.medals[0] == 0, "snapshot alias");
        });
        test("save/round-trip-preferences", () -> {
            GameModel m = new GameModel(); m.onboarded = true; m.settings.sound = false; m.settings.haptics = false; m.settings.highContrast = true; m.settings.reduceMotion = true;
            GameModel r = new GameModel(SaveCodec.decode(SaveCodec.encode(m.snapshot())));
            require(r.onboarded && !r.settings.sound && !r.settings.haptics && r.settings.highContrast && r.settings.reduceMotion, "preferences");
        });
        test("save/checksum-rejects-corruption", () -> { byte[] bytes = SaveCodec.encode(new GameModel().snapshot()); bytes[25] ^= 1; expectRejected(bytes); });
        test("save/truncation-and-oversize-rejected", () -> {
            byte[] bytes = SaveCodec.encode(new GameModel().snapshot()); expectRejected(Arrays.copyOf(bytes, bytes.length - 1)); expectRejected(new byte[SaveCodec.MAX_BYTES + 1]);
        });
        test("save/future-version-specific-error", () -> {
            byte[] bytes = SaveCodec.encode(new GameModel().snapshot()); bytes[7] = 2; boolean future = false;
            try { SaveCodec.decode(bytes); } catch (SaveCodec.FutureVersionException expected) { future = true; } require(future, "future version");
        });
        test("save/invalid-model-state-rejected", () -> {
            GameModel.Snapshot s = new GameModel().snapshot(); s.angle = Double.NaN; boolean rejected = false;
            try { SaveCodec.encode(s); } catch (IllegalArgumentException expected) { rejected = true; } require(rejected, "nonfinite angle");
        });
        test("store/corrupt-current-recovers-previous-with-evidence", () -> {
            Path dir = temporary(); try {
                SaveStore store = new SaveStore(dir.toFile()); store.load(); GameModel m = new GameModel(); m.onboarded = true;
                require(store.save(m.snapshot()), "first save"); m.settings.sound = false; require(store.save(m.snapshot()), "second save");
                byte[] corrupt = {1,2,3,4}; Files.write(dir.resolve("session.orbit"), corrupt);
                SaveStore retry = new SaveStore(dir.toFile()); SaveStore.LoadResult result = retry.load();
                require(result.snapshot != null && result.snapshot.settings.sound && !result.writeBlocked, "recovery");
                require(Arrays.equals(Files.readAllBytes(dir.resolve("session.orbit")), corrupt), "corrupt source overwritten before save");
                try (java.util.stream.Stream<Path> files = Files.list(dir)) { require(files.anyMatch(p -> p.getFileName().toString().contains("rejected-")), "evidence missing"); }
                require(retry.save(result.snapshot), "save after recovery"); require(new SaveStore(dir.toFile()).load().snapshot != null, "recovered save");
            } finally { removeTemporary(dir); }
        });
        test("store/future-current-preserved-and-blocks-save", () -> {
            Path dir = temporary(); try {
                byte[] future = SaveCodec.encode(new GameModel().snapshot()); future[7] = 2; Files.write(dir.resolve("session.orbit"), future);
                SaveStore store = new SaveStore(dir.toFile()); require(store.load().writeBlocked, "future not blocked");
                require(!store.save(new GameModel().snapshot()) && Arrays.equals(Files.readAllBytes(dir.resolve("session.orbit")), future), "future overwritten");
            } finally { removeTemporary(dir); }
        });
        test("store/compact-future-schema-preserved-before-v1-shape-check", () -> {
            Path dir = temporary(); try {
                byte[] future = java.nio.ByteBuffer.allocate(8).putInt(0x4f524254).putInt(99).array();
                Files.write(dir.resolve("session.orbit"), future);
                SaveStore store = new SaveStore(dir.toFile()); SaveStore.LoadResult result = store.load();
                require(result.writeBlocked && result.snapshot == null, "compact future schema not protected");
                require(!store.save(new GameModel().snapshot()), "compact future schema allowed replacement");
                require(Arrays.equals(Files.readAllBytes(dir.resolve("session.orbit")), future), "compact future bytes changed");
                try (java.util.stream.Stream<Path> files = Files.list(dir)) {
                    require(files.noneMatch(p -> p.getFileName().toString().contains("rejected-")), "future schema mislabeled corrupt");
                }
            } finally { removeTemporary(dir); }
        });
        test("store/oversized-primary-is-preserved-and-blocks-writes", () -> {
            Path dir = temporary(); try {
                Files.write(dir.resolve("session.orbit"), new byte[SaveCodec.MAX_BYTES + 1]);
                SaveStore store = new SaveStore(dir.toFile()); require(store.load().writeBlocked && !store.save(new GameModel().snapshot()), "oversize not protected");
                require(Files.size(dir.resolve("session.orbit")) == SaveCodec.MAX_BYTES + 1, "oversize changed");
            } finally { removeTemporary(dir); }
        });
        test("store/truncated-current-and-backup-preserved", () -> {
            Path dir = temporary(); try {
                Files.write(dir.resolve("session.orbit"), new byte[]{8,9}); Files.write(dir.resolve("session.previous.orbit"), new byte[]{3,4});
                SaveStore store = new SaveStore(dir.toFile()); SaveStore.LoadResult result = store.load();
                require(result.snapshot == null && !result.writeBlocked && !result.message.isEmpty(), "corrupt notice");
                try (java.util.stream.Stream<Path> files = Files.list(dir)) { require(files.filter(p -> p.getFileName().toString().contains("rejected-")).count() == 2, "both corrupt files not preserved"); }
                require(store.save(new GameModel().snapshot()), "fresh save");
            } finally { removeTemporary(dir); }
        });
        test("store/missing-current-recovers-valid-previous", () -> {
            Path dir = temporary(); try {
                GameModel m = new GameModel(); m.onboarded = true; Files.write(dir.resolve("session.previous.orbit"), SaveCodec.encode(m.snapshot()));
                SaveStore.LoadResult result = new SaveStore(dir.toFile()).load(); require(result.snapshot != null && result.snapshot.onboarded, "missing primary");
            } finally { removeTemporary(dir); }
        });
        System.out.println("RESULT " + passed + " tests passed");
    }
}
