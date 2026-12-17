package com.salehalayed.orbitatelier;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioManager;
import android.media.SoundPool;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

/** Four small, original synthesized cues. No recorded or third-party sound assets. */
final class OrbitSound implements AutoCloseable {
    static final int LAUNCH = 0, SPARK = 1, DOCK = 2, LOST = 3;
    private final SoundPool pool;
    private final AudioManager audio;
    private final int[] samples = new int[4];
    private final boolean[] ready = new boolean[4];
    private final List<Integer> streams = new ArrayList<>();
    private boolean closed;

    OrbitSound(Context context) {
        audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        pool = new SoundPool.Builder().setMaxStreams(4).setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()).build();
        pool.setOnLoadCompleteListener((ignored, sample, result) -> {
            synchronized (OrbitSound.this) {
                if (closed) return;
                for (int i = 0; i < samples.length; i++) if (samples[i] == sample) ready[i] = result == 0;
            }
        });
        File folder = new File(context.getCacheDir(), "orbit-tones");
        if (!folder.isDirectory() && !folder.mkdirs()) return;
        for (int cue = 0; cue < samples.length; cue++) {
            File wav = new File(folder, "original-" + cue + "-v1.wav");
            try {
                if (!wav.isFile()) {
                    try (FileOutputStream out = new FileOutputStream(wav)) { out.write(wave(cue)); }
                }
                synchronized (this) { samples[cue] = pool.load(wav.getAbsolutePath(), 1); }
            } catch (IOException ignored) {
                // The game remains fully playable without optional effects or cache access.
            }
        }
    }

    synchronized void play(int cue) {
        if (closed || cue < 0 || cue >= samples.length || !ready[cue]) return;
        if (audio != null && audio.getRingerMode() != AudioManager.RINGER_MODE_NORMAL) return;
        int stream = pool.play(samples[cue], .34f, .34f, 1, 0, 1);
        if (stream != 0) streams.add(stream);
        if (streams.size() > 24) streams.remove(0);
    }
    synchronized void stop() {
        if (closed) return;
        for (int stream : streams) pool.stop(stream);
        streams.clear();
    }
    @Override public synchronized void close() {
        if (closed) return;
        stop(); closed = true; pool.release();
    }

    private static byte[] wave(int cue) throws IOException {
        int rate = 22050;
        double seconds = cue == DOCK ? .26 : cue == LOST ? .2 : .11;
        int count = (int) (rate * seconds), bytes = count * 2;
        ByteArrayOutputStream out = new ByteArrayOutputStream(44 + bytes);
        ascii(out, "RIFF"); word(out, 36 + bytes, 4); ascii(out, "WAVEfmt "); word(out, 16, 4);
        word(out, 1, 2); word(out, 1, 2); word(out, rate, 4); word(out, rate * 2, 4);
        word(out, 2, 2); word(out, 16, 2); ascii(out, "data"); word(out, bytes, 4);
        for (int i = 0; i < count; i++) {
            double t = i / (double) rate, progress = i / (double) count;
            double frequency = cue == LAUNCH ? 260 + progress * 300 : cue == SPARK ? 880 : cue == DOCK ? 523.25 : 260 - progress * 100;
            double phase = cue == LAUNCH ? 2 * Math.PI * (260 * t + 150 / seconds * t * t)
                    : cue == LOST ? 2 * Math.PI * (260 * t - 50 / seconds * t * t) : 2 * Math.PI * frequency * t;
            double sample = Math.sin(phase);
            if (cue == DOCK) sample = .6 * sample + .25 * Math.sin(2 * Math.PI * 659.25 * t) + .15 * Math.sin(2 * Math.PI * 783.99 * t);
            double envelope = Math.min(1, t / .008) * Math.pow(1 - progress, 2);
            short pcm = (short) Math.round(sample * envelope * 12000);
            word(out, pcm & 0xffff, 2);
        }
        return out.toByteArray();
    }
    private static void ascii(ByteArrayOutputStream out, String text) throws IOException { out.write(text.getBytes(java.nio.charset.StandardCharsets.US_ASCII)); }
    private static void word(ByteArrayOutputStream out, int value, int bytes) { for (int i = 0; i < bytes; i++) out.write((value >>> (8 * i)) & 255); }
}
