package com.salehalayed.orbitatelier;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataInputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.UUID;

/** Separate debug-only inventory. Gameplay save/reset files are never touched. */
final class LocalRewardInventory implements RewardedCosmetic.Storage {
    private static final Object IO_LOCK = new Object();
    private static final int MAGIC = 0x4f524349, MAX_BYTES = 64;
    private final File directory, current;
    LocalRewardInventory(File directory) {
        this.directory = directory; current = new File(directory, "rose.inventory");
    }

    @Override public RewardedCosmetic.Inventory load() {
        synchronized (IO_LOCK) {
            if (!current.exists()) return RewardedCosmetic.Inventory.empty();
            try {
                byte[] encoded = read();
                if (encoded.length < 8) throw new IOException("Incomplete inventory header");
                try (DataInputStream input = new DataInputStream(new ByteArrayInputStream(encoded))) {
                    if (input.readInt() != MAGIC) throw new IOException("Unknown inventory");
                    int version = input.readInt();
                    if (version != 1) return new RewardedCosmetic.Inventory(version, false, false);
                    if (encoded.length != 42 || !MessageDigest.isEqual(
                            Arrays.copyOfRange(encoded, 10, 42), digest(Arrays.copyOf(encoded, 10)))) {
                        throw new IOException("Invalid inventory checksum");
                    }
                    int owned = input.readUnsignedByte(), enabled = input.readUnsignedByte();
                    if (owned > 1 || enabled > 1) throw new IOException("Invalid inventory flags");
                    return new RewardedCosmetic.Inventory(1, owned == 1, enabled == 1);
                }
            } catch (IOException failure) {
                throw new IllegalStateException("Existing local inventory remains protected", failure);
            }
        }
    }
    @Override public boolean save(RewardedCosmetic.Inventory inventory) {
        if (!inventory.valid()) return false;
        synchronized (IO_LOCK) {
            File pending = null;
            try {
                // Recheck before replacement, so a new/unknown file appearing after load is retained.
                if (!load().valid()) return false;
                if (!directory.isDirectory() && !directory.mkdirs()) return false;
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                try (DataOutputStream output = new DataOutputStream(bytes)) {
                    output.writeInt(MAGIC); output.writeInt(1);
                    output.writeBoolean(inventory.owned); output.writeBoolean(inventory.enabled);
                    output.write(digest(bytes.toByteArray()));
                }
                byte[] encoded = bytes.toByteArray();
                pending = new File(directory, "rose.pending-" + UUID.randomUUID());
                try (FileOutputStream output = new FileOutputStream(pending)) {
                    output.write(encoded); output.flush(); output.getFD().sync();
                }
                Files.move(pending.toPath(), current.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
                return MessageDigest.isEqual(encoded, read());
            } catch (IOException | IllegalStateException failure) {
                return false;
            } finally {
                if (pending != null && pending.exists()) {
                    try { Files.delete(pending.toPath()); } catch (IOException ignored) { /* Retain an uncommitted private file. */ }
                }
            }
        }
    }
    private byte[] read() throws IOException {
        long length = current.length();
        if (length < 0 || length > MAX_BYTES) throw new IOException("Inventory size limit");
        byte[] bytes = new byte[(int) length];
        try (FileInputStream input = new FileInputStream(current)) {
            int offset = 0;
            while (offset < bytes.length) {
                int count = input.read(bytes, offset, bytes.length - offset);
                if (count < 0) throw new IOException("Truncated inventory");
                offset += count;
            }
            if (input.read() != -1) throw new IOException("Inventory changed while reading");
        }
        return bytes;
    }
    private static byte[] digest(byte[] bytes) throws IOException {
        try { return MessageDigest.getInstance("SHA-256").digest(bytes); }
        catch (NoSuchAlgorithmException failure) { throw new IOException("Missing digest", failure); }
    }
}
