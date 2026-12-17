package com.salehalayed.orbitatelier;

import android.app.Activity;
import android.content.pm.ApplicationInfo;
import android.os.Build;
import android.os.Debug;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Process;
import android.os.SystemClock;
import android.util.Log;
import android.view.Display;
import android.view.FrameMetrics;
import android.view.Window;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStreamWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.util.UUID;

/** Explicit debug-only on-device diagnostics. No automatic collection, analytics or upload. */
final class OrbitFrameMetrics implements AutoCloseable {
    private static final String TAG = "OrbitPerformance";
    private final Activity activity;
    private final HandlerThread observerThread = new HandlerThread("OrbitFrameMetrics");
    private final HandlerThread reporterThread = new HandlerThread("OrbitFrameReporter");
    private final Handler observer, reporter;
    private final Window.OnFrameMetricsAvailableListener listener;
    private final FrameStatistics statistics = new FrameStatistics(FrameStatistics.MAX_RETAINED_FRAMES);
    private final long startedElapsed = SystemClock.elapsedRealtime();
    private final long initialPssKb = Debug.getPss();
    private final String sessionId = UUID.randomUUID().toString();
    private boolean closed, reportScheduled;
    private long captureNumber, reportsSuperseded;
    // At most one waiting snapshot and one being written, even if lifecycle events recur
    // faster than storage can accept receipts. Coalesced checkpoints are counted explicitly.
    private Capture pendingCapture;

    static OrbitFrameMetrics startIfRequested(Activity activity) {
        boolean debug = (activity.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0;
        return debug && activity.getIntent().getBooleanExtra("orbit.qa.frameMetrics", false)
                ? new OrbitFrameMetrics(activity) : null;
    }

    private OrbitFrameMetrics(Activity activity) {
        this.activity = activity;
        statistics.reset(refreshRateAtStart(activity));
        observerThread.start(); reporterThread.start();
        observer = new Handler(observerThread.getLooper());
        reporter = new Handler(reporterThread.getLooper());
        listener = (window, metrics, reportDrops) -> {
            synchronized (OrbitFrameMetrics.this) {
                if (closed) return;
                // FrameMetrics is reused by Android: read primitive values in this callback.
                statistics.record(metrics.getMetric(FrameMetrics.TOTAL_DURATION),
                        metrics.getMetric(FrameMetrics.FIRST_DRAW_FRAME) == 1,
                        Build.VERSION.SDK_INT >= 31 ? metrics.getMetric(FrameMetrics.DEADLINE) : -1,
                        reportDrops);
            }
        };
        activity.getWindow().addOnFrameMetricsAvailableListener(listener, observer);
    }

    @SuppressWarnings("deprecation")
    private static double refreshRateAtStart(Activity activity) {
        Display display = activity.getWindow().getDecorView().getDisplay();
        // startIfRequested runs during onCreate, before decor is normally attached.
        if (display == null && activity.getWindowManager() != null) {
            display = activity.getWindowManager().getDefaultDisplay();
        }
        return display == null ? Double.NaN : display.getRefreshRate();
    }

    @Override public void close() { writeCheckpoint("activity_destroyed", true); }

    void checkpoint(String reason) { writeCheckpoint(reason, false); }

    private synchronized void writeCheckpoint(String reason, boolean finalCapture) {
        if (closed) return;
        if (finalCapture) {
            closed = true;
            activity.getWindow().removeOnFrameMetricsAvailableListener(listener);
            observerThread.quitSafely();
        }
        Capture capture = new Capture(statistics.snapshot(), reason, ++captureNumber,
                SystemClock.elapsedRealtime() - startedElapsed, finalCapture);
        if (pendingCapture != null) reportsSuperseded++;
        pendingCapture = capture;
        if (!reportScheduled) {
            reportScheduled = true;
            reporter.post(this::writePendingCaptures);
        }
    }

    private void writePendingCaptures() {
        while (true) {
            final Capture capture;
            final long superseded;
            synchronized (this) {
                capture = pendingCapture;
                pendingCapture = null;
                if (capture == null) {
                    reportScheduled = false;
                    if (closed) reporterThread.quitSafely();
                    return;
                }
                superseded = reportsSuperseded;
            }
            writeCapture(capture, superseded);
        }
    }

    private void writeCapture(Capture capture, long superseded) {
        try {
            File directory = new File(activity.getFilesDir(), "qa");
            if (!directory.isDirectory() && !directory.mkdirs()) {
                throw new IOException("Cannot create diagnostic directory");
            }
            File output = new File(directory, "frames-" + System.currentTimeMillis() + "-"
                    + UUID.randomUUID() + ".json");
            File pending = new File(output.getAbsolutePath() + ".pending");
            try (FileOutputStream stream = new FileOutputStream(pending);
                    Writer writer = new OutputStreamWriter(stream, StandardCharsets.UTF_8)) {
                writer.write("{\n  \"schema_version\": 2,\n"
                        + "  \"measurement\": \"Window.FrameMetrics.TOTAL_DURATION; debug opt-in\",\n"
                        + "  \"scope\": \"cumulative_activity_window\",\n"
                        + "  \"population_cut\": \"metric_callbacks_delivered_before_checkpoint\",\n"
                        + "  \"capture_session_id\": " + FrameStatistics.quote(sessionId) + ",\n"
                        + "  \"capture_reason\": " + FrameStatistics.quote(capture.reason) + ",\n"
                        + "  \"capture_sequence\": " + capture.sequence + ",\n"
                        + "  \"final_capture\": " + capture.finalCapture + ",\n"
                        + "  \"app_package\": " + FrameStatistics.quote(activity.getPackageName()) + ",\n"
                        + "  \"process_id\": " + Process.myPid() + ",\n"
                        + "  \"device_model\": " + FrameStatistics.quote(Build.MODEL) + ",\n"
                        + "  \"manufacturer\": " + FrameStatistics.quote(Build.MANUFACTURER) + ",\n"
                        + "  \"api_level\": " + Build.VERSION.SDK_INT + ",\n"
                        + "  \"os_release\": " + FrameStatistics.quote(Build.VERSION.RELEASE) + ",\n"
                        + "  \"duration_ms\": " + capture.durationMillis + ",\n"
                        + "  \"process_pss_start_kib\": " + initialPssKb + ",\n"
                        + "  \"process_pss_at_report_kib\": " + Debug.getPss() + ",\n"
                        + "  \"capture_reports_superseded_before_emit\": " + superseded + ",\n"
                        + "  \"frame_statistics\": ");
                // Stream bounded samples directly; avoid large boxed lists and JSON copies.
                capture.statistics.writeJson(writer, true);
                writer.write(",\n  \"limits\": \"Cumulative whole Activity, including menus and resumes. "
                        + "Do not sum checkpoints. Observed reports only; diagnostic overhead present. "
                        + "Metric-report drops are not display-frame drops. Refresh fallback is an estimate. "
                        + "No FPS, input latency, presentation, thermal, battery or physical-device classification. "
                        + "Attach source/APK hashes, scenario and device provenance separately.\"\n}\n");
                writer.flush();
                stream.getFD().sync();
            }
            // An interrupted/failed write remains visibly pending; only a successful rename
            // constitutes a complete receipt. Do not delete prior evidence.
            if (!pending.renameTo(output)) throw new IOException("Diagnostic receipt rename failed");
            Log.i(TAG, "{\"event\":\"capture_written\",\"capture_session_id\":"
                    + FrameStatistics.quote(sessionId) + ",\"capture_sequence\":" + capture.sequence
                    + ",\"file\":" + FrameStatistics.quote(output.getName()) + "}");
        } catch (Exception failure) {
            // Diagnostics must not interrupt offline play or player-save persistence.
            Log.w(TAG, "{\"event\":\"capture_write_failed\",\"capture_session_id\":"
                    + FrameStatistics.quote(sessionId) + ",\"capture_sequence\":" + capture.sequence
                    + ",\"error_type\":" + FrameStatistics.quote(failure.getClass().getSimpleName()) + "}");
        }
    }

    private static final class Capture {
        final FrameStatistics.Snapshot statistics;
        final String reason;
        final long sequence, durationMillis;
        final boolean finalCapture;
        Capture(FrameStatistics.Snapshot statistics, String reason, long sequence,
                long durationMillis, boolean finalCapture) {
            this.statistics = statistics; this.reason = reason; this.sequence = sequence;
            this.durationMillis = durationMillis; this.finalCapture = finalCapture;
        }
    }
}
