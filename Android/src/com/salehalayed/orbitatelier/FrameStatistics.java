package com.salehalayed.orbitatelier;

import java.io.IOException;
import java.io.StringWriter;
import java.io.Writer;
import java.util.Arrays;

/**
 * Android-free, bounded statistics for delivered Window.FrameMetrics reports.
 * Callers serialize access. This does not measure FPS, input latency or display presentation.
 */
final class FrameStatistics {
    static final int MAX_RETAINED_FRAMES = 200_000;
    private final long[] retained;
    private int size;
    private double startRefreshHz;
    private long observedReports, firstDraws, invalidDurations, observedFrames, overflowFrames;
    private long metricReportsDropped, invalidDropCountReports, observedMaximum;
    private long reportedDeadlineFrames, atOrOverReportedDeadline;
    private long refreshEstimateFrames, atOrOverRefreshEstimate, unavailableBudgetFrames;

    FrameStatistics(int capacity) {
        if (capacity <= 0 || capacity > MAX_RETAINED_FRAMES) {
            throw new IllegalArgumentException("capacity must be between 1 and " + MAX_RETAINED_FRAMES);
        }
        retained = new long[capacity];
        reset(Double.NaN);
    }

    void reset(double refreshHz) {
        size = 0;
        startRefreshHz = Double.isFinite(refreshHz) && refreshHz > 0 ? refreshHz : Double.NaN;
        observedReports = firstDraws = invalidDurations = observedFrames = overflowFrames = 0;
        metricReportsDropped = invalidDropCountReports = observedMaximum = 0;
        reportedDeadlineFrames = atOrOverReportedDeadline = 0;
        refreshEstimateFrames = atOrOverRefreshEstimate = unavailableBudgetFrames = 0;
    }

    void record(long totalDurationNs, boolean firstDraw, long reportedDeadlineNs, int reportDrops) {
        observedReports++;
        if (reportDrops >= 0) metricReportsDropped += reportDrops;
        else invalidDropCountReports++;
        // First-draw exclusion takes precedence; the populations remain disjoint.
        if (firstDraw) { firstDraws++; return; }
        if (totalDurationNs < 0) { invalidDurations++; return; }

        observedFrames++;
        observedMaximum = Math.max(observedMaximum, totalDurationNs);
        if (size < retained.length) retained[size++] = totalDurationNs;
        else overflowFrames++;

        if (reportedDeadlineNs > 0) {
            reportedDeadlineFrames++;
            // Android documents TOTAL_DURATION < DEADLINE as meeting this budget.
            if (totalDurationNs >= reportedDeadlineNs) atOrOverReportedDeadline++;
        } else if (Double.isFinite(startRefreshHz)) {
            refreshEstimateFrames++;
            // A start-only refresh estimate is not an actual per-frame deadline.
            if (totalDurationNs >= 1_000_000_000.0 / startRefreshHz) atOrOverRefreshEstimate++;
        } else {
            unavailableBudgetFrames++;
        }
    }

    Snapshot snapshot() {
        return new Snapshot(Arrays.copyOf(retained, size), retained.length, startRefreshHz,
                observedReports, firstDraws, invalidDurations, observedFrames, overflowFrames,
                metricReportsDropped, invalidDropCountReports, observedMaximum,
                reportedDeadlineFrames, atOrOverReportedDeadline,
                refreshEstimateFrames, atOrOverRefreshEstimate, unavailableBudgetFrames);
    }

    static final class Snapshot {
        private final long[] retained;
        final int sampleLimit;
        final double startRefreshHz;
        final long observedReports, firstDraws, invalidDurations, observedFrames, overflowFrames;
        final long metricReportsDropped, invalidDropCountReports, observedMaximum;
        final long reportedDeadlineFrames, atOrOverReportedDeadline;
        final long refreshEstimateFrames, atOrOverRefreshEstimate, unavailableBudgetFrames;

        private Snapshot(long[] retained, int sampleLimit, double startRefreshHz,
                long observedReports, long firstDraws, long invalidDurations, long observedFrames,
                long overflowFrames, long metricReportsDropped, long invalidDropCountReports,
                long observedMaximum, long reportedDeadlineFrames, long atOrOverReportedDeadline,
                long refreshEstimateFrames, long atOrOverRefreshEstimate, long unavailableBudgetFrames) {
            this.retained = retained;
            this.sampleLimit = sampleLimit;
            this.startRefreshHz = startRefreshHz;
            this.observedReports = observedReports;
            this.firstDraws = firstDraws;
            this.invalidDurations = invalidDurations;
            this.observedFrames = observedFrames;
            this.overflowFrames = overflowFrames;
            this.metricReportsDropped = metricReportsDropped;
            this.invalidDropCountReports = invalidDropCountReports;
            this.observedMaximum = observedMaximum;
            this.reportedDeadlineFrames = reportedDeadlineFrames;
            this.atOrOverReportedDeadline = atOrOverReportedDeadline;
            this.refreshEstimateFrames = refreshEstimateFrames;
            this.atOrOverRefreshEstimate = atOrOverRefreshEstimate;
            this.unavailableBudgetFrames = unavailableBudgetFrames;
        }

        int retainedFrames() { return retained.length; }
        long[] copyRetainedDurations() { return retained.clone(); }

        Quantiles quantiles() {
            long[] sorted = retained.clone();
            Arrays.sort(sorted);
            return new Quantiles(percentile(sorted, 50), percentile(sorted, 95),
                    percentile(sorted, 99), sorted.length == 0 ? null : sorted[sorted.length - 1]);
        }

        String summaryJson() {
            StringWriter writer = new StringWriter();
            try { writeJson(writer, false); }
            catch (IOException impossible) { throw new AssertionError(impossible); }
            return writer.toString();
        }

        void writeJson(Writer writer, boolean includeRetainedSamples) throws IOException {
            Quantiles quantiles = quantiles();
            writer.write("{\"observed_metric_reports\":" + observedReports
                    + ",\"first_draw_reports_excluded\":" + firstDraws
                    + ",\"invalid_duration_reports_excluded\":" + invalidDurations
                    + ",\"observed_frames\":" + observedFrames
                    + ",\"retained_frames\":" + retained.length
                    + ",\"overflow_frames\":" + overflowFrames
                    + ",\"sample_limit\":" + sampleLimit
                    + ",\"sample_cap_reached\":" + (retained.length == sampleLimit)
                    + ",\"percentile_population\":\"" + (overflowFrames == 0
                        ? "observed_valid_non_first_reports" : "retained_prefix_valid_non_first_reports") + "\""
                    + ",\"percentile_method\":\"nearest_rank\""
                    + ",\"retained_p50_total_duration_ns\":" + quantiles.p50
                    + ",\"retained_p95_total_duration_ns\":" + quantiles.p95
                    + ",\"retained_p99_total_duration_ns\":" + quantiles.p99
                    + ",\"retained_max_total_duration_ns\":" + quantiles.maximum
                    + ",\"observed_max_total_duration_ns\":" + (observedFrames == 0 ? null : observedMaximum)
                    + ",\"metric_reports_dropped\":" + metricReportsDropped
                    + ",\"invalid_drop_count_reports\":" + invalidDropCountReports
                    + ",\"reported_deadline_frames\":" + reportedDeadlineFrames
                    + ",\"at_or_over_reported_deadline\":" + atOrOverReportedDeadline
                    + ",\"start_refresh_estimate_frames\":" + refreshEstimateFrames
                    + ",\"at_or_over_start_refresh_estimate\":" + atOrOverRefreshEstimate
                    + ",\"frame_budget_unavailable_frames\":" + unavailableBudgetFrames
                    + ",\"start_refresh_hz\":" + (Double.isFinite(startRefreshHz) ? startRefreshHz : null));
            if (includeRetainedSamples) {
                writer.write(",\"retained_total_duration_ns\":[");
                for (int index = 0; index < retained.length; index++) {
                    if (index != 0) writer.write(',');
                    writer.write(Long.toString(retained[index]));
                }
                writer.write(']');
            }
            writer.write('}');
        }

        private static Long percentile(long[] sorted, int percent) {
            if (sorted.length == 0) return null;
            int rank = (int) (((long) sorted.length * percent + 99) / 100);
            return sorted[rank - 1];
        }
    }

    static final class Quantiles {
        final Long p50, p95, p99, maximum;
        private Quantiles(Long p50, Long p95, Long p99, Long maximum) {
            this.p50 = p50; this.p95 = p95; this.p99 = p99; this.maximum = maximum;
        }
    }

    static String quote(String value) {
        if (value == null) return "null";
        StringBuilder result = new StringBuilder("\"");
        for (int i = 0; i < value.length(); i++) {
            char character = value.charAt(i);
            switch (character) {
                case '"': result.append("\\\""); break;
                case '\\': result.append("\\\\"); break;
                case '\b': result.append("\\b"); break;
                case '\f': result.append("\\f"); break;
                case '\n': result.append("\\n"); break;
                case '\r': result.append("\\r"); break;
                case '\t': result.append("\\t"); break;
                default:
                    if (character < 0x20) {
                        result.append("\\u00");
                        result.append("0123456789abcdef".charAt(character >> 4));
                        result.append("0123456789abcdef".charAt(character & 15));
                    } else result.append(character);
            }
        }
        return result.append('"').toString();
    }
}

