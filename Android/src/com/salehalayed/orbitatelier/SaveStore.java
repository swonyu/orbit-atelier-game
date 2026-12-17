package com.salehalayed.orbitatelier;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.UUID;

/**
 * App-private local persistence. Keep one verified previous save and preserve rejected bytes.
 * A newer-version save blocks writes: playing an older app can never downgrade it silently.
 * Source and behavior are not accepted until the recovery tests run on the target filesystem.
 */
public final class SaveStore {
    private static final Object PROCESS_IO_LOCK = new Object();
    private final File directory, current, previous;
    private byte[] lastValidBytes;
    private boolean loaded, writeBlocked;
    private String error = "";

    public static final class LoadResult {
        public final GameModel.Snapshot snapshot;
        public final String message;
        public final boolean writeBlocked;
        LoadResult(GameModel.Snapshot snapshot, String message, boolean blocked) {
            this.snapshot = snapshot; this.message = message; this.writeBlocked = blocked;
        }
    }

    public SaveStore(File directory) {
        this.directory = directory;
        current = new File(directory, "session.orbit");
        previous = new File(directory, "session.previous.orbit");
    }
    public LoadResult load() {
        synchronized (PROCESS_IO_LOCK) {
            loaded = true; writeBlocked = false; error = ""; lastValidBytes = null;
            if (!directory.isDirectory() && !directory.mkdirs()) {
                writeBlocked = true; error = "Local saving is unavailable. Your existing files have not been changed.";
                return new LoadResult(null, error, true);
            }
            boolean currentRejected = false;
            if (current.exists()) {
                try {
                    byte[] data = readBounded(current);
                    GameModel.Snapshot state = SaveCodec.decode(data);
                    lastValidBytes = data;
                    return new LoadResult(state, "", false);
                } catch (SaveCodec.FutureVersionException future) {
                    writeBlocked = true; error = "A save from a newer Orbit Atelier version is preserved. This session cannot save progress.";
                    return new LoadResult(null, error, true);
                } catch (IOException invalid) {
                    currentRejected = true;
                    if (!preserve(current)) {
                        writeBlocked = true;
                        error = "Your last save could not be read or safely preserved. You can play, but saving is paused to protect it.";
                        return new LoadResult(null, error, true);
                    }
                }
            }
            if (previous.exists()) {
                try {
                    byte[] data = readBounded(previous);
                    GameModel.Snapshot state = SaveCodec.decode(data);
                    lastValidBytes = data;
                    error = "Recovered your previous local save. Any unreadable file has been preserved.";
                    return new LoadResult(state, error, false);
                } catch (SaveCodec.FutureVersionException future) {
                    writeBlocked = true; error = "A previous save needs a newer version. Existing saves are preserved; this session cannot save progress.";
                    return new LoadResult(null, error, true);
                } catch (IOException invalid) {
                    if (!preserve(previous)) {
                        writeBlocked = true; error = "Your previous save could not be safely preserved. Saving is paused to protect it.";
                        return new LoadResult(null, error, true);
                    }
                    error = "Your saved progress could not be read. The original files are preserved; a new local session is ready.";
                }
            } else if (currentRejected) {
                error = "Your saved progress could not be read. The original file is preserved; a new local session is ready.";
            }
            return new LoadResult(null, error, false);
        }
    }

    /** Serialize saves in call order; pass a detached GameModel.snapshot(), never a live model. */
    public boolean save(GameModel.Snapshot state) {
        synchronized (PROCESS_IO_LOCK) {
            if (!loaded) load();
            if (writeBlocked) return false;
            try {
                byte[] data = SaveCodec.encode(state);
                // Rotate only bytes that this store decoded or successfully wrote. A rejected
                // primary must never displace the known-good previous save during recovery.
                if (lastValidBytes != null) atomicWrite(previous, lastValidBytes);
                atomicWrite(current, data);
                lastValidBytes = data;
                error = "";
                return true;
            } catch (IOException | IllegalArgumentException failure) {
                error = "Progress could not be saved. Your previous valid save is retained. Please try again.";
                return false;
            }
        }
    }
    public String lastError() { synchronized (PROCESS_IO_LOCK) { return error; } }
    public boolean writesBlocked() { synchronized (PROCESS_IO_LOCK) { return writeBlocked; } }

    private boolean preserve(File source) {
        // No reading or copying unbounded corrupt data. Keep oversized files in place and block
        // writes instead of risking storage exhaustion or deleting irreplaceable evidence.
        if (!source.isFile() || source.length() > SaveCodec.MAX_BYTES) return false;
        File target = new File(directory, source.getName() + ".rejected-" + UUID.randomUUID());
        try {
            byte[] bytes = readBounded(source);
            try (FileOutputStream out = new FileOutputStream(target)) {
                out.write(bytes); out.flush(); out.getFD().sync();
            }
            return target.length() == source.length();
        } catch (IOException failure) { return false; }
    }
    private static byte[] readBounded(File file) throws IOException {
        long length = file.length();
        if (length < 0 || length > SaveCodec.MAX_BYTES) throw new IOException("Save size exceeds safety bounds.");
        try (FileInputStream in = new FileInputStream(file)) {
            byte[] bytes = new byte[(int) length];
            int offset = 0;
            while (offset < bytes.length) {
                int count = in.read(bytes, offset, bytes.length - offset);
                if (count < 0) throw new IOException("Truncated save.");
                offset += count;
            }
            if (in.read() != -1) throw new IOException("Save changed while being read.");
            return bytes;
        }
    }
    private void atomicWrite(File target, byte[] data) throws IOException {
        File temporary = new File(directory, target.getName() + ".pending-" + UUID.randomUUID());
        boolean committed = false;
        try {
            try (FileOutputStream out = new FileOutputStream(temporary)) {
                out.write(data); out.flush(); out.getFD().sync();
            }
            // If the filesystem cannot replace atomically, fail and keep the existing save.
            Files.move(temporary.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
            committed = true;
        } finally {
            if (!committed) Files.deleteIfExists(temporary.toPath());
        }
    }
}
