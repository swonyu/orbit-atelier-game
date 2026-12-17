package com.salehalayed.orbitatelier;

import java.util.Arrays;
import java.nio.file.Files;
import java.nio.file.Path;

/** Host checks for measured sizing and the local-test cosmetic contract; no Android runtime claim. */
public final class CandidateTests {
    private static int passed;
    private interface Check { void run() throws Exception; }
    private static void test(String name, Check check) throws Exception {
        check.run(); passed++; System.out.println("PASS " + name);
    }
    private static void require(boolean condition, String reason) {
        if (!condition) throw new AssertionError(reason);
    }
    private static final class MemoryInventory implements RewardedCosmetic.Storage {
        RewardedCosmetic.Inventory value = RewardedCosmetic.Inventory.empty();
        int reads, writes, successfulWrites;
        boolean fail, throwOnSave;
        @Override public RewardedCosmetic.Inventory load() { reads++; return value; }
        @Override public boolean save(RewardedCosmetic.Inventory next) {
            writes++;
            if (throwOnSave) throw new IllegalStateException("Simulated storage error");
            if (fail) return false;
            value = next; successfulWrites++; return true;
        }
    }
    private static RewardedCosmetic open(MemoryInventory storage) {
        RewardedCosmetic reward = new RewardedCosmetic(true, true, storage);
        reward.setSceneActive(true); reward.setPermission(RewardedCosmetic.Permission.ALLOWED);
        return reward;
    }
    private static RewardedCosmetic.Token advance(RewardedCosmetic reward, int phase) {
        RewardedCosmetic.Token token = reward.begin(); require(token != null, "offer should begin");
        if (phase >= 1) require(reward.loaded(token), "load");
        if (phase >= 2) require(reward.present(token), "present");
        return token;
    }
    private static void removeTemporary(Path directory) throws Exception {
        try (java.util.stream.Stream<Path> paths = Files.walk(directory)) {
            for (Path path : (Iterable<Path>) paths.sorted(java.util.Comparator.reverseOrder())::iterator) Files.delete(path);
        }
    }

    public static void main(String[] args) throws Exception {
        test("layout/measured-safe-width-excludes-side-insets-once", () -> {
            int safe = ViewportSizing.contentExtent(1080, 120, 60);
            require(safe == 900, "side cutout/navigation inset");
            require(ViewportSizing.columnWidth(safe, 0, 0, 2040) == 900, "measured child must not subtract insets twice");
            require(ViewportSizing.contentExtent(900, 60, 60) == 780, "column content padding");
        });
        test("layout/resized-parent-shrinks-and-expands-with-width-cap", () -> {
            int[] parentWidths = {1440, 720, 320, 900, 2200};
            int[] expected = {1360, 720, 320, 900, 1360};
            for (int i = 0; i < parentWidths.length; i++) {
                require(ViewportSizing.columnWidth(parentWidths[i], 0, 0, 1360) == expected[i], "resize " + i);
            }
        });
        test("layout/invalid-or-zero-measurements-never-wrap-negative", () -> {
            require(ViewportSizing.contentExtent(10, Integer.MAX_VALUE, Integer.MAX_VALUE) == 0, "padding overflow");
            require(ViewportSizing.columnWidth(-1, 0, 0, 680) == 0, "unmeasured width");
            require(ViewportSizing.boardHeight(0, 800, 2) == 0, "unmeasured board");
            require(ViewportSizing.boardHeight(500, 0, 2) == 0, "unmeasured viewport");
            require(ViewportSizing.boardHeight(500, 800, Float.NaN) == 0, "invalid density");
        });
        test("layout/board-responds-to-safe-viewport-and-narrow-content", () -> {
            int portrait = ViewportSizing.boardHeight(640, 1500, 2);
            int landscape = ViewportSizing.boardHeight(640, 600, 2);
            require(portrait == 795 && landscape == 520, "actual viewport height must matter");
            int narrow = ViewportSizing.boardHeight(180, 600, 2);
            require(narrow == 260, "narrow content caps aspect-fit height");
        });
        test("layout/dialogs-fit-tiny-safe-windows", () -> {
            for (int extent : new int[]{1, 80, 200, 320, 800, 2000}) {
                int w = ViewportSizing.dialogWidth(extent, 56, 1240);
                int h = ViewportSizing.dialogHeight(extent, 96, 480);
                require(w >= 1 && w <= extent && h >= 1 && h <= extent, "dialog overflow at " + extent);
            }
        });
        test("reward/production-and-default-launches-never-access-inventory", () -> {
            for (boolean[] gates : new boolean[][]{{false, false}, {false, true}, {true, false}}) {
                MemoryInventory storage = new MemoryInventory();
                RewardedCosmetic reward = new RewardedCosmetic(gates[0], gates[1], storage);
                reward.setSceneActive(true); reward.setPermission(RewardedCosmetic.Permission.ALLOWED);
                require(!reward.isTestMode() && reward.begin() == null && !reward.setRoseEnabled(true), "disabled launch");
                require(!reward.roseEnabled() && storage.reads == 0 && storage.writes == 0, "release inventory access");
            }
        });
        test("reward/every-initial-gate-blocks-grant", () -> {
            MemoryInventory storage = new MemoryInventory();
            RewardedCosmetic reward = new RewardedCosmetic(true, true, storage);
            require(reward.begin() == null, "inactive/unknown");
            reward.setSceneActive(true); require(reward.begin() == null, "unknown permission");
            reward.setPermission(RewardedCosmetic.Permission.DECLINED); require(reward.begin() == null, "declined permission");
            reward.setPermission(RewardedCosmetic.Permission.ALLOWED); reward.setAvailable(false);
            require(reward.begin() == null && !reward.owned() && storage.writes == 0, "offline fixture");
        });
        test("reward/load-and-present-cannot-earn-prematurely", () -> {
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            RewardedCosmetic.Token token = reward.begin();
            require(!reward.earned(token) && !reward.present(token), "out of order");
            require(reward.loaded(token), "load"); require(!reward.earned(token), "ready is not earned");
            require(reward.present(token), "present");
            require(!reward.owned() && storage.writes == 0, "no implicit reward");
        });
        test("reward/exactly-one-grant-and-no-second-offer", () -> {
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            RewardedCosmetic.Token token = advance(reward, 2);
            require(reward.earned(token), "earned callback");
            require(!reward.earned(token) && !reward.loaded(token) && !reward.present(token), "repeated callbacks");
            require(storage.successfulWrites == 1 && reward.owned() && reward.roseEnabled(), "single durable grant");
            reward.dismiss(token); require(reward.begin() == null, "owned cosmetic cannot offer again");
        });
        test("reward/cancel-dismiss-failure-before-earn-grant-nothing", () -> {
            for (int phase = 0; phase < 3; phase++) for (int ending = 0; ending < 3; ending++) {
                MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
                RewardedCosmetic.Token token = advance(reward, phase);
                if (ending == 0) reward.cancel(token);
                else if (ending == 1) reward.dismiss(token);
                else reward.failed(token);
                require(!reward.earned(token) && !reward.owned() && storage.writes == 0, "cancel at phase " + phase);
                require(reward.canOffer(), "explicit retry remains possible");
            }
        });
        test("reward/stale-modal-and-provider-events-cannot-own-retry", () -> {
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            RewardedCosmetic.Token old = advance(reward, 2); reward.cancel(old);
            RewardedCosmetic.Token current = advance(reward, 2);
            require(old != current && !reward.earned(old) && !reward.failed(old) && !reward.dismiss(old) && !reward.cancel(old), "stale event accepted");
            require(reward.earned(current) && storage.successfulWrites == 1, "current attempt lost");
        });
        test("reward/cross-controller-and-null-callbacks-rejected", () -> {
            RewardedCosmetic reward = open(new MemoryInventory()); RewardedCosmetic.Token current = advance(reward, 2);
            RewardedCosmetic other = open(new MemoryInventory()); RewardedCosmetic.Token foreign = advance(other, 2);
            require(!reward.earned(foreign) && !reward.cancel(foreign) && !reward.earned(null), "foreign token");
            require(reward.earned(current), "valid token");
        });
        test("reward/background-invalidates-every-pending-phase", () -> {
            for (int phase = 0; phase < 3; phase++) {
                MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
                RewardedCosmetic.Token token = advance(reward, phase);
                reward.setSceneActive(false); require(reward.begin() == null, "background offer");
                reward.setSceneActive(true);
                require(!reward.loaded(token) && !reward.present(token) && !reward.earned(token), "background token revived");
                require(storage.writes == 0 && reward.canOffer(), "foreground explicit offer");
            }
        });
        test("reward/permission-withdrawal-and-offline-do-not-revive-attempts", () -> {
            for (int phase = 0; phase < 3; phase++) for (boolean offline : new boolean[]{false, true}) {
                MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
                RewardedCosmetic.Token token = advance(reward, phase);
                if (offline) { reward.setAvailable(false); reward.setAvailable(true); }
                else { reward.setPermission(RewardedCosmetic.Permission.DECLINED); reward.setPermission(RewardedCosmetic.Permission.ALLOWED); }
                require(!reward.earned(token) && !reward.loaded(token) && !reward.present(token), "closed gate revived token");
                require(storage.writes == 0 && reward.canOffer(), "retry after gate reopened");
            }
        });
        test("reward/earned-inventory-survives-dismiss-failure-and-closed-gates", () -> {
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            RewardedCosmetic.Token token = advance(reward, 2); require(reward.earned(token), "grant");
            reward.setSceneActive(false); reward.setPermission(RewardedCosmetic.Permission.DECLINED); reward.setAvailable(false);
            reward.failed(token); reward.dismiss(token); reward.cancel();
            require(reward.owned() && reward.roseEnabled() && storage.successfulWrites == 1, "earned reward revoked");
        });
        test("reward/palette-preference-and-ownership-survive-relaunch", () -> {
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            require(reward.earned(advance(reward, 2)), "grant");
            require(reward.setRoseEnabled(false), "disable palette");
            RewardedCosmetic relaunched = open(storage);
            require(relaunched.owned() && !relaunched.roseEnabled() && !relaunched.canOffer(), "relaunch preference");
            require(relaunched.setRoseEnabled(true) && relaunched.roseEnabled(), "reenable owned palette");
        });
        test("reward/unknown-or-inconsistent-inventory-stays-protected", () -> {
            for (RewardedCosmetic.Inventory bad : new RewardedCosmetic.Inventory[]{
                    new RewardedCosmetic.Inventory(7, true, true), new RewardedCosmetic.Inventory(1, false, true), null}) {
                MemoryInventory storage = new MemoryInventory(); storage.value = bad;
                RewardedCosmetic reward = open(storage);
                require(reward.inventoryBlocked() && reward.begin() == null && !reward.setRoseEnabled(true), "unknown inventory modified");
                require(storage.writes == 0 && storage.value == bad, "protected inventory overwrite");
            }
        });
        test("reward/storage-failure-never-announces-durable-grant", () -> {
            MemoryInventory storage = new MemoryInventory(); storage.fail = true; RewardedCosmetic reward = open(storage);
            RewardedCosmetic.Token token = advance(reward, 2);
            require(!reward.earned(token) && !reward.owned() && !reward.error().isEmpty(), "failed save granted");
            require(!open(storage).owned(), "failed grant survived relaunch");
            storage.fail = false; require(reward.earned(token), "explicit retry after storage recovers");
            require(storage.successfulWrites == 1 && !reward.earned(token), "retried grant duplicated");
        });
        test("reward/storage-exception-retains-disabled-palette-preference", () -> {
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            require(reward.earned(advance(reward, 2)) && reward.setRoseEnabled(false), "prepare owned disabled palette");
            storage.throwOnSave = true;
            require(!reward.setRoseEnabled(true) && !reward.roseEnabled(), "failed preference change");
            require(!open(storage).roseEnabled(), "prior durable preference changed");
        });
        test("inventory/atomic-file-round-trip-keeps-earned-and-disabled-palette", () -> {
            Path directory = Files.createTempDirectory("orbit-reward-inventory-");
            try {
                LocalRewardInventory file = new LocalRewardInventory(directory.toFile());
                RewardedCosmetic reward = new RewardedCosmetic(true, true, file);
                reward.setSceneActive(true); reward.setPermission(RewardedCosmetic.Permission.ALLOWED);
                require(reward.earned(advance(reward, 2)) && reward.setRoseEnabled(false), "write inventory");
                RewardedCosmetic restored = new RewardedCosmetic(true, true, new LocalRewardInventory(directory.toFile()));
                require(restored.owned() && !restored.roseEnabled(), "actual file round-trip");
                try (java.util.stream.Stream<Path> files = Files.list(directory)) {
                    require(files.count() == 1, "unexpected pending files after atomic replacement");
                }
            } finally { removeTemporary(directory); }
        });
        test("inventory/future-compact-header-is-never-overwritten", () -> {
            Path directory = Files.createTempDirectory("orbit-reward-future-");
            try {
                byte[] future = {0x4f, 0x52, 0x43, 0x49, 0, 0, 0, 7};
                Path current = directory.resolve("rose.inventory"); Files.write(current, future);
                LocalRewardInventory file = new LocalRewardInventory(directory.toFile());
                require(file.load().version == 7, "future header");
                require(!file.save(new RewardedCosmetic.Inventory(1, true, true)), "future inventory replaced");
                require(Arrays.equals(Files.readAllBytes(current), future), "future bytes changed");
            } finally { removeTemporary(directory); }
        });
        test("inventory/corrupt-file-is-protected-even-after-prior-load", () -> {
            Path directory = Files.createTempDirectory("orbit-reward-corrupt-");
            try {
                LocalRewardInventory file = new LocalRewardInventory(directory.toFile());
                RewardedCosmetic reward = new RewardedCosmetic(true, true, file);
                reward.setSceneActive(true); reward.setPermission(RewardedCosmetic.Permission.ALLOWED);
                RewardedCosmetic.Token token = advance(reward, 2);
                byte[] corrupt = {12, 13, 14}; Path current = directory.resolve("rose.inventory"); Files.write(current, corrupt);
                require(!reward.earned(token) && !reward.owned(), "corrupt late inventory replaced");
                require(Arrays.equals(Files.readAllBytes(current), corrupt), "corrupt bytes changed");
                RewardedCosmetic reopened = new RewardedCosmetic(true, true, new LocalRewardInventory(directory.toFile()));
                require(reopened.inventoryBlocked(), "corrupt inventory accepted");
            } finally { removeTemporary(directory); }
        });
        test("inventory/checksum-and-oversize-errors-preserve-input", () -> {
            Path directory = Files.createTempDirectory("orbit-reward-bounds-");
            try {
                LocalRewardInventory file = new LocalRewardInventory(directory.toFile());
                require(file.save(new RewardedCosmetic.Inventory(1, true, false)), "setup inventory");
                Path current = directory.resolve("rose.inventory");
                byte[] checksum = Files.readAllBytes(current); checksum[41] ^= 1;
                for (byte[] rejected : new byte[][]{checksum, new byte[65]}) {
                    Files.write(current, rejected);
                    require(!file.save(RewardedCosmetic.Inventory.empty()), "invalid inventory replaced");
                    require(Arrays.equals(Files.readAllBytes(current), rejected), "rejected input changed");
                }
            } finally { removeTemporary(directory); }
        });
        test("reward/full-campaign-remains-independent-of-disabled-denied-offline", () -> {
            for (int scenario = 0; scenario < 3; scenario++) {
                MemoryInventory storage = new MemoryInventory();
                RewardedCosmetic reward = new RewardedCosmetic(scenario != 0, true, storage);
                reward.setSceneActive(true);
                reward.setPermission(scenario == 1 ? RewardedCosmetic.Permission.DECLINED : RewardedCosmetic.Permission.ALLOWED);
                if (scenario == 2) reward.setAvailable(false);
                GameModel model = new GameModel();
                for (int stage = 0; stage < 24; stage++) {
                    require(reward.begin() == null, "closed offer"); model.guide(); model.launch();
                    for (int tick = 0; tick < 750 && model.phase == GameModel.Phase.FLYING; tick++) model.tick();
                    require(model.phase == GameModel.Phase.WON && model.medals[stage] == 3, "campaign stage " + stage);
                    model = new GameModel(SaveCodec.decode(SaveCodec.encode(model.snapshot())));
                    if (stage < 23) model.next();
                }
                require(model.totalMedals() == 72 && storage.writes == 0, "reward gated campaign");
            }
        });
        test("reward/preview-keeps-paused-flight-and-reset-keeps-inventory", () -> {
            GameModel model = new GameModel(); model.guide(); model.launch(); model.tick(); model.pause();
            byte[] before = SaveCodec.encode(model.snapshot());
            MemoryInventory storage = new MemoryInventory(); RewardedCosmetic reward = open(storage);
            require(reward.earned(advance(reward, 2)), "local grant");
            reward.cancel();
            require(Arrays.equals(before, SaveCodec.encode(model.snapshot())) && model.phase == GameModel.Phase.PAUSED, "preview changed flight");
            model.resetProgress(); require(reward.owned() && open(storage).owned(), "game reset removed separate inventory");
        });
        System.out.println("RESULT " + passed + " passed");
    }
}
