package com.salehalayed.orbitatelier;

/**
 * Local-test reward protocol, independent of gameplay and Android. There is no ad provider.
 * A caller must prove both a debuggable app and an explicit test launch before enabling it.
 */
public final class RewardedCosmetic {
    public enum Permission { UNKNOWN, ALLOWED, DECLINED }
    public enum Phase { IDLE, LOADING, READY, PRESENTING, EARNED }
    public static final class Token { private Token() {} }
    public static final class Inventory {
        public final int version;
        public final boolean owned, enabled;
        public Inventory(int version, boolean owned, boolean enabled) {
            this.version = version; this.owned = owned; this.enabled = enabled;
        }
        public static Inventory empty() { return new Inventory(1, false, false); }
        public boolean valid() { return version == 1 && (!enabled || owned); }
    }
    public interface Storage {
        Inventory load();
        /** True only after storage has confirmed the requested replacement. */
        boolean save(Inventory inventory);
    }

    private final boolean testMode;
    private final Storage storage;
    private Inventory inventory = Inventory.empty();
    private Permission permission = Permission.UNKNOWN;
    private Phase phase = Phase.IDLE;
    private Token token;
    private boolean active, available = true, inventoryBlocked;
    private String error = "";

    public RewardedCosmetic(boolean debuggable, boolean explicitlyRequested, Storage storage) {
        testMode = debuggable && explicitlyRequested;
        this.storage = storage;
        if (!testMode) return; // Release/default launches must not even read test inventory.
        try {
            Inventory loaded = storage == null ? null : storage.load();
            if (loaded == null || !loaded.valid()) throw new IllegalStateException("Unknown local inventory");
            inventory = loaded;
        } catch (RuntimeException failure) {
            inventoryBlocked = true;
            error = "The local preview inventory is protected. No rewards or preference changes will be saved.";
        }
    }

    public boolean isTestMode() { return testMode; }
    public boolean owned() { return testMode && inventory.owned; }
    public boolean roseEnabled() { return owned() && inventory.enabled; }
    public boolean inventoryBlocked() { return inventoryBlocked; }
    public boolean available() { return available; }
    public Permission permission() { return permission; }
    public Phase phase() { return phase; }
    public String error() { return error; }

    public void setSceneActive(boolean value) {
        active = value;
        if (!value) cancel();
    }
    public void setAvailable(boolean value) {
        available = value;
        if (!value) cancel();
    }
    public void setPermission(Permission value) {
        permission = value == null ? Permission.UNKNOWN : value;
        if (permission != Permission.ALLOWED) cancel();
    }
    private boolean gatesOpen() {
        return testMode && active && available && permission == Permission.ALLOWED && !inventoryBlocked;
    }
    public boolean canOffer() { return gatesOpen() && !inventory.owned && phase == Phase.IDLE; }
    public Token begin() {
        if (!canOffer()) return null;
        token = new Token(); phase = Phase.LOADING; error = "";
        return token;
    }
    public boolean loaded(Token candidate) {
        if (!matches(candidate, Phase.LOADING)) return false;
        phase = Phase.READY; return true;
    }
    public boolean present(Token candidate) {
        if (!matches(candidate, Phase.READY)) return false;
        phase = Phase.PRESENTING; return true;
    }
    public boolean earned(Token candidate) {
        if (!matches(candidate, Phase.PRESENTING) || inventory.owned) return false;
        Inventory granted = new Inventory(1, true, true);
        if (!commit(granted)) return false;
        inventory = granted; phase = Phase.EARNED;
        return true;
    }
    private boolean matches(Token candidate, Phase expected) {
        return candidate != null && candidate == token && phase == expected && gatesOpen();
    }
    public boolean setRoseEnabled(boolean value) {
        if (!testMode || !inventory.owned || inventoryBlocked) return false;
        if (inventory.enabled == value) return true;
        Inventory changed = new Inventory(1, true, value);
        if (!commit(changed)) return false;
        inventory = changed; return true;
    }
    private boolean commit(Inventory changed) {
        try {
            if (storage != null && storage.save(changed)) { error = ""; return true; }
        } catch (RuntimeException ignored) { /* Keep the last verified inventory. */ }
        error = "The saved preview could not be confirmed. Reopen the app to check it, or try again.";
        return false;
    }
    public boolean dismiss(Token candidate) { return cancel(candidate); }
    public boolean failed(Token candidate) { return cancel(candidate); }
    public boolean cancel(Token candidate) {
        if (candidate == null || candidate != token) return false;
        cancel(); return true;
    }
    public void cancel() { token = null; phase = Phase.IDLE; }
}
