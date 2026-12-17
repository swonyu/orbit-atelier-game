package com.salehalayed.orbitatelier;

import static com.salehalayed.orbitatelier.OrbitCore.*;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.IOException;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Versioned, bounded, SHA-256 checked local save envelope. No Java object deserialization. */
public final class SaveCodec {
    private SaveCodec() {}
    public static final int VERSION = 1, MAX_BYTES = 65536;
    private static final int MAGIC = 0x4f524254;
    public static final class FutureVersionException extends IOException {
        private static final long serialVersionUID = 1L;
        public FutureVersionException(int version) { super("Save version " + version + " needs a newer app."); }
    }
    public static byte[] encode(GameModel.Snapshot state) throws IOException {
        validate(state);
        ByteArrayOutputStream data = new ByteArrayOutputStream();
        try (DataOutputStream out = new DataOutputStream(data)) {
            out.writeInt(state.stageIndex);
            out.writeInt(state.medals.length); for (int value : state.medals) out.writeInt(value);
            out.writeUTF(state.phase.name());
            out.writeBoolean(state.flight != null);
            if (state.flight != null) writeFlight(out, state.flight);
            out.writeInt(state.trail.size()); for (Vec point : state.trail) writeVec(out, point);
            out.writeDouble(state.angle); out.writeDouble(state.power); out.writeInt(state.attempts);
            out.writeBoolean(state.guided); out.writeBoolean(state.onboarded);
            out.writeBoolean(state.settings.sound); out.writeBoolean(state.settings.haptics);
            out.writeBoolean(state.settings.reduceMotion); out.writeBoolean(state.settings.highContrast);
        }
        byte[] payload = data.toByteArray();
        ByteArrayOutputStream envelope = new ByteArrayOutputStream();
        try (DataOutputStream out = new DataOutputStream(envelope)) {
            out.writeInt(MAGIC); out.writeInt(VERSION); out.writeInt(payload.length);
            out.write(payload); out.write(digest(payload));
        }
        byte[] encoded = envelope.toByteArray();
        if (encoded.length > MAX_BYTES) throw new IOException("Save exceeds size limit.");
        return encoded;
    }
    public static GameModel.Snapshot decode(byte[] encoded) throws IOException {
        if (encoded == null || encoded.length < 8 || encoded.length > MAX_BYTES) throw new IOException("Invalid save size.");
        try (DataInputStream envelope = new DataInputStream(new ByteArrayInputStream(encoded))) {
            if (envelope.readInt() != MAGIC) throw new IOException("Unrecognized save header.");
            int version = envelope.readInt();
            if (version > VERSION) throw new FutureVersionException(version);
            if (version != VERSION) throw new IOException("Unsupported save version.");
            // A newer schema may have a different envelope shape; protect it before
            // applying version 1's length and checksum requirements.
            if (encoded.length < 44) throw new IOException("Invalid version 1 save size.");
            int count = envelope.readInt();
            if (count < 0 || count != encoded.length - 44) throw new IOException("Invalid save envelope length.");
            byte[] payload = new byte[count], expected = new byte[32];
            envelope.readFully(payload); envelope.readFully(expected);
            if (!MessageDigest.isEqual(expected, digest(payload))) throw new IOException("Save checksum mismatch.");
            try (DataInputStream in = new DataInputStream(new ByteArrayInputStream(payload))) {
                GameModel.Snapshot state = new GameModel.Snapshot();
                state.stageIndex = in.readInt();
                int medals = in.readInt(); if (medals != 24) throw new IOException("Invalid medal count.");
                state.medals = new int[medals]; for (int i = 0; i < medals; i++) state.medals[i] = in.readInt();
                try { state.phase = GameModel.Phase.valueOf(in.readUTF()); }
                catch (IllegalArgumentException error) { throw new IOException("Invalid saved phase.", error); }
                if (in.readBoolean()) state.flight = readFlight(in);
                int points = in.readInt(); if (points < 0 || points > 600) throw new IOException("Invalid trail length.");
                state.trail = new ArrayList<>(); for (int i = 0; i < points; i++) state.trail.add(readVec(in));
                state.angle = in.readDouble(); state.power = in.readDouble(); state.attempts = in.readInt();
                state.guided = in.readBoolean(); state.onboarded = in.readBoolean();
                state.settings.sound = in.readBoolean(); state.settings.haptics = in.readBoolean();
                state.settings.reduceMotion = in.readBoolean(); state.settings.highContrast = in.readBoolean();
                if (in.available() != 0) throw new IOException("Unexpected trailing save data.");
                try { validate(state); }
                catch (IllegalArgumentException error) { throw new IOException("Invalid saved state: " + error.getMessage(), error); }
                return state;
            }
        }
    }
    static void writeFlight(DataOutputStream out, FlightState state) throws IOException {
        writeVec(out, state.position); writeVec(out, state.velocity); out.writeDouble(state.elapsed);
        List<Integer> collected = new ArrayList<>(state.collected); java.util.Collections.sort(collected);
        out.writeInt(collected.size()); for (int index : collected) out.writeInt(index);
        out.writeUTF(state.status.name());
    }
    static FlightState readFlight(DataInputStream in) throws IOException {
        Vec position = readVec(in), velocity = readVec(in); double elapsed = in.readDouble();
        int count = in.readInt(); if (count < 0 || count > 3) throw new IOException("Invalid spark count.");
        Set<Integer> collected = new HashSet<>();
        for (int i = 0; i < count; i++) if (!collected.add(in.readInt())) throw new IOException("Duplicate spark index.");
        Status status;
        try { status = Status.valueOf(in.readUTF()); }
        catch (IllegalArgumentException error) { throw new IOException("Invalid flight status.", error); }
        return new FlightState(position, velocity, elapsed, collected, status);
    }
    private static void writeVec(DataOutputStream out, Vec value) throws IOException { out.writeDouble(value.x); out.writeDouble(value.y); }
    private static Vec readVec(DataInputStream in) throws IOException { return new Vec(in.readDouble(), in.readDouble()); }
    private static byte[] digest(byte[] value) throws IOException {
        try { return MessageDigest.getInstance("SHA-256").digest(value); }
        catch (NoSuchAlgorithmException error) { throw new IOException("SHA-256 unavailable", error); }
    }
    public static void validate(GameModel.Snapshot state) {
        require(state != null && state.settings != null && state.phase != null, "missing fields");
        require(state.stageIndex >= 0 && state.stageIndex < 24, "stage bounds");
        require(state.medals != null && state.medals.length == 24, "medal count");
        boolean gap = false; int lastCompleted = -1;
        for (int i = 0; i < state.medals.length; i++) {
            int medal = state.medals[i]; require(medal >= 0 && medal <= 3, "medal bounds");
            if (medal == 0) gap = true;
            else { require(!gap, "noncontiguous progression"); lastCompleted = i; }
        }
        require(state.stageIndex <= Math.min(23, lastCompleted + 1), "locked stage");
        require(Double.isFinite(state.angle) && state.angle >= -180 && state.angle <= 180, "angle bounds");
        require(Double.isFinite(state.power) && state.power >= 70 && state.power <= 260, "power bounds");
        require(state.attempts >= 0, "attempt bounds");
        require(state.trail != null && state.trail.size() <= 600, "trail size");
        for (Vec point : state.trail) require(point != null && point.finite() && inWorld(point), "invalid trail");
        if (state.phase == GameModel.Phase.READY) {
            require(state.flight == null && state.trail.isEmpty(), "ready state has a flight");
            return;
        }
        FlightState flight = state.flight;
        require(flight != null && flight.position != null && flight.velocity != null && flight.status != null, "missing flight");
        require(flight.position.finite() && inWorld(flight.position) && flight.velocity.finite(), "invalid flight vector");
        require(flight.velocity.length() <= 100000, "invalid velocity magnitude");
        require(Double.isFinite(flight.elapsed) && flight.elapsed >= 0 && flight.elapsed <= MAXIMUM_FLIGHT_TIME, "flight time");
        for (Integer index : flight.collected) require(index != null && index >= 0 && index < 3, "spark bounds");
        if (state.phase == GameModel.Phase.FLYING || state.phase == GameModel.Phase.PAUSED) {
            require(flight.status == Status.FLYING && flight.elapsed < MAXIMUM_FLIGHT_TIME, "active terminal flight");
        } else if (state.phase == GameModel.Phase.WON) {
            require(flight.status == Status.DOCKED, "won flight status");
            require(state.medals[state.stageIndex] >= new Engine(Stages.ALL.get(state.stageIndex), flight).medal(), "missing earned medal");
        } else require(flight.status == Status.LOST, "lost flight status");
    }
    private static boolean inWorld(Vec point) { return point.x >= 5.999999 && point.x <= 354.000001 && point.y >= 5.999999 && point.y <= 514.000001; }
    private static void require(boolean condition, String reason) { if (!condition) throw new IllegalArgumentException(reason); }
}
