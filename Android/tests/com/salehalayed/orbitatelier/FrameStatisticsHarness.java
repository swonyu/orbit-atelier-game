package com.salehalayed.orbitatelier;

import java.io.IOException;
import java.io.StringWriter;
import java.io.Writer;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.Arrays;

/** Pure-host regression checks. This harness provides no Android/device evidence. */
public final class FrameStatisticsHarness {
    private static int passed;
    private FrameStatisticsHarness() { }

    public static void main(String[] arguments) throws Exception {
        run("invalid capacities are rejected", () -> {
            for (int capacity : new int[] {-1, 0, FrameStatistics.MAX_RETAINED_FRAMES + 1}) {
                boolean rejected = false;
                try { new FrameStatistics(capacity); }
                catch (IllegalArgumentException expected) { rejected = true; }
                check(rejected, "accepted invalid capacity " + capacity);
            }
        });
        run("empty evidence has null quantiles and maximum", () -> {
            FrameStatistics.Snapshot sample = fresh(3, 60).snapshot();
            check(sample.quantiles().p50 == null && sample.quantiles().p95 == null
                    && sample.quantiles().p99 == null && sample.quantiles().maximum == null, "empty quantiles");
            check(sample.summaryJson().contains("\"observed_max_total_duration_ns\":null"), "empty max");
            partitions(sample);
        });
        run("a valid zero duration is retained", () -> {
            FrameStatistics stats = fresh(2, 60);
            stats.record(0, false, 100, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.observedFrames, 1, "valid zero");
            equal(sample.quantiles().p99.longValue(), 0, "zero percentile");
            equal(sample.observedMaximum, 0, "zero max");
            partitions(sample);
        });
        run("one sample has identical percentile ranks", () -> {
            FrameStatistics stats = fresh(2, 60);
            stats.record(42, false, -1, 0);
            quantiles(stats.snapshot(), 42, 42, 42, 42);
        });
        run("two sample nearest rank median is the lower value", () -> {
            FrameStatistics stats = fresh(2, 60);
            stats.record(20, false, -1, 0); stats.record(10, false, -1, 0);
            quantiles(stats.snapshot(), 10, 20, 20, 20);
        });
        run("twenty sample p95 resolves to rank nineteen", () -> {
            FrameStatistics stats = fresh(20, 60);
            for (int value = 20; value >= 1; value--) stats.record(value, false, -1, 0);
            quantiles(stats.snapshot(), 10, 19, 20, 20);
        });
        run("hundred sample p99 resolves to rank ninety nine", () -> {
            FrameStatistics stats = fresh(100, 60);
            for (int value = 100; value >= 1; value--) stats.record(value, false, -1, 0);
            quantiles(stats.snapshot(), 50, 95, 99, 100);
        });
        run("unsorted repetitions retain arrival order", () -> {
            FrameStatistics stats = fresh(5, 60);
            long[] arrivals = {40, 10, 40, 0, 20};
            for (long value : arrivals) stats.record(value, false, -1, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            quantiles(sample, 20, 40, 40, 40);
            check(Arrays.equals(sample.copyRetainedDurations(), arrivals), "sorting changed raw order");
        });
        run("long durations do not overflow sums or comparisons", () -> {
            FrameStatistics stats = fresh(3, 60);
            stats.record(Long.MAX_VALUE, false, Long.MAX_VALUE, 0);
            stats.record(Long.MAX_VALUE - 1, false, Long.MAX_VALUE, 0);
            stats.record(0, false, 1, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            quantiles(sample, Long.MAX_VALUE - 1, Long.MAX_VALUE, Long.MAX_VALUE, Long.MAX_VALUE);
            equal(sample.atOrOverReportedDeadline, 1, "long deadline");
            partitions(sample);
        });
        run("exact capacity is distinct from overflow", () -> {
            FrameStatistics stats = fresh(2, 60);
            stats.record(1, false, -1, 0); stats.record(2, false, -1, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.overflowFrames, 0, "premature overflow");
            check(sample.summaryJson().contains("\"sample_cap_reached\":true"), "full flag");
            check(sample.summaryJson().contains("\"percentile_population\":\"observed_valid_non_first_reports\""),
                    "exact cap incorrectly labeled prefix");
        });
        run("late worst frames survive retention overflow in aggregates", () -> {
            FrameStatistics.Snapshot sample = overflowFixture();
            equal(sample.observedFrames, 4, "observed");
            equal(sample.retainedFrames(), 2, "retained");
            equal(sample.overflowFrames, 2, "overflow");
            equal(sample.observedMaximum, 100, "late maximum");
            equal(sample.atOrOverReportedDeadline, 2, "late deadline counts");
            quantiles(sample, 1, 2, 2, 2);
            check(sample.summaryJson().contains("retained_prefix_valid_non_first_reports"), "prefix label");
            partitions(sample);
        });
        run("first draw invalid reports and report losses are independent", () -> {
            FrameStatistics stats = fresh(3, 60);
            stats.record(-1, true, -1, 3);
            stats.record(-1, false, -1, 2);
            stats.record(0, false, 1, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.observedReports, 3, "reports");
            equal(sample.firstDraws, 1, "first draw precedence");
            equal(sample.invalidDurations, 1, "invalid non-first");
            equal(sample.metricReportsDropped, 5, "independent metric drops");
            partitions(sample);
        });
        run("invalid negative drop count cannot subtract known losses", () -> {
            FrameStatistics stats = fresh(2, 60);
            stats.record(1, false, -1, 5); stats.record(2, false, -1, -3);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.metricReportsDropped, 5, "loss accounting");
            equal(sample.invalidDropCountReports, 1, "invalid report-drop count");
            equal(sample.observedFrames, 2, "duration remains valid");
        });
        run("reported deadline comparison handles below equal and above", () -> {
            FrameStatistics stats = fresh(3, 60);
            for (long duration : new long[] {9, 10, 11}) stats.record(duration, false, 10, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.reportedDeadlineFrames, 3, "deadline population");
            equal(sample.atOrOverReportedDeadline, 2, "deadline boundary");
            equal(sample.refreshEstimateFrames, 0, "not double counted");
            partitions(sample);
        });
        run("fractional sixty hertz fallback keeps nanosecond boundary", () -> {
            FrameStatistics stats = fresh(3, 60);
            for (long duration : new long[] {16_666_666, 16_666_667, 33_333_334}) {
                stats.record(duration, false, -1, 0);
            }
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.refreshEstimateFrames, 3, "fallback population");
            equal(sample.atOrOverRefreshEstimate, 2, "fractional threshold");
            equal(sample.reportedDeadlineFrames, 0, "estimate is not a reported deadline");
            partitions(sample);
        });
        run("exact refresh fallback boundary is explicit at or over", () -> {
            FrameStatistics stats = fresh(2, 125);
            stats.record(7_999_999, false, -1, 0); stats.record(8_000_000, false, -1, 0);
            equal(stats.snapshot().atOrOverRefreshEstimate, 1, "exact threshold");
        });
        run("per frame deadlines take priority over start refresh", () -> {
            FrameStatistics stats = fresh(2, 120);
            stats.record(12_000_000, false, 16_000_000, 0);
            stats.record(7_000_000, false, 6_000_000, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.reportedDeadlineFrames, 2, "reported population");
            equal(sample.atOrOverReportedDeadline, 1, "per frame deadline");
            equal(sample.refreshEstimateFrames, 0, "no fallback mixing");
        });
        run("mixed valid and unavailable deadlines form disjoint populations", () -> {
            FrameStatistics stats = fresh(3, 100);
            stats.record(10, false, 10, 0);
            stats.record(10, false, -1, 0);
            stats.record(10, false, 0, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.reportedDeadlineFrames, 1, "reported");
            equal(sample.refreshEstimateFrames, 2, "unavailable fallback");
            equal(sample.unavailableBudgetFrames, 0, "budget available");
            partitions(sample);
        });
        run("invalid refresh never fabricates sixty hertz or nonfinite JSON", () -> {
            for (double refresh : new double[] {0, -1, Double.NaN, Double.POSITIVE_INFINITY,
                    Double.NEGATIVE_INFINITY}) {
                FrameStatistics stats = fresh(3, refresh);
                stats.record(10, false, -1, 0); stats.record(10, false, 0, 0);
                stats.record(10, false, 10, 0);
                FrameStatistics.Snapshot sample = stats.snapshot();
                equal(sample.unavailableBudgetFrames, 2, "unavailable budget");
                equal(sample.reportedDeadlineFrames, 1, "deadline remains usable");
                equal(sample.refreshEstimateFrames, 0, "no invented refresh");
                String json = sample.summaryJson();
                check(json.contains("\"start_refresh_hz\":null")
                        && !json.contains("NaN") && !json.contains("Infinity"), "valid JSON number");
                partitions(sample);
            }
        });
        run("snapshots remain independent of later records and resets", () -> {
            FrameStatistics stats = fresh(3, 120);
            stats.record(10, false, -1, 7);
            FrameStatistics.Snapshot earlier = stats.snapshot();
            stats.record(20, false, -1, 0);
            stats.reset(60);
            stats.record(30, false, 40, 0);
            equal(earlier.observedFrames, 1, "snapshot changed");
            equal(earlier.metricReportsDropped, 7, "snapshot losses changed");
            check(earlier.startRefreshHz == 120, "snapshot refresh changed");
            quantiles(earlier, 10, 10, 10, 10);
            FrameStatistics.Snapshot current = stats.snapshot();
            equal(current.observedReports, 1, "reset reports");
            equal(current.metricReportsDropped, 0, "reset drops");
            quantiles(current, 30, 30, 30, 30);
            partitions(current);
        });
        run("exported sample arrays cannot mutate immutable snapshots", () -> {
            FrameStatistics stats = fresh(2, 60);
            stats.record(5, false, -1, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            sample.copyRetainedDurations()[0] = 99;
            quantiles(sample, 5, 5, 5, 5);
        });
        run("streaming serialization preserves raw order and JSON escaping", () -> {
            FrameStatistics stats = fresh(3, 60);
            stats.record(3, false, -1, 0); stats.record(1, false, -1, 0);
            stats.record(2, false, -1, 0);
            StringWriter output = new StringWriter();
            stats.snapshot().writeJson(output, true);
            check(output.toString().contains("\"retained_total_duration_ns\":[3,1,2]"), "raw order");
            check(FrameStatistics.quote("\"\\\n\r\t\b\f\u0001 Ω").equals(
                    "\"\\\"\\\\\\n\\r\\t\\b\\f\\u0001 Ω\""), "JSON quoting");
            check(FrameStatistics.quote(null).equals("null"), "null quoting");
        });
        run("sustained high refresh workload is bounded with late evidence preserved", () -> {
            FrameStatistics stats = fresh(FrameStatistics.MAX_RETAINED_FRAMES, 120);
            for (int value = 1; value <= 240_000; value++) stats.record(value, false, 220_000, 0);
            FrameStatistics.Snapshot sample = stats.snapshot();
            equal(sample.retainedFrames(), 200_000, "bounded retained");
            equal(sample.overflowFrames, 40_000, "explicit overflow");
            equal(sample.observedMaximum, 240_000, "post cap maximum");
            equal(sample.atOrOverReportedDeadline, 20_001, "post cap deadline count");
            quantiles(sample, 100_000, 190_000, 198_000, 200_000);
            CountingWriter output = new CountingWriter();
            sample.writeJson(output, true);
            check(output.characters > 1_000_000, "full bounded stream");
            check(output.largestChunk < 4096, "large raw temporary string");
            partitions(sample);
        });
        run("failed output cannot be mistaken for complete serialization", () -> {
            Writer failing = new Writer() {
                @Override public void write(char[] value, int offset, int length) throws IOException {
                    throw new IOException("expected test failure");
                }
                @Override public void flush() { }
                @Override public void close() { }
            };
            boolean failed = false;
            try { overflowFixture().writeJson(failing, true); }
            catch (IOException expected) { failed = true; }
            check(failed, "write failure swallowed");
        });

        if (arguments.length > 0) {
            Path directory = Paths.get(arguments[0]);
            Files.createDirectories(directory);
            writeFixture(directory.resolve("empty.json"), fresh(3, Double.NaN).snapshot());
            writeFixture(directory.resolve("overflow.json"), overflowFixture());
            FrameStatistics mixed = fresh(4, 120);
            mixed.record(-1, true, -1, 2); mixed.record(-1, false, -1, 0);
            mixed.record(8_000_000, false, 8_000_000, 0);
            mixed.record(9_000_000, false, -1, 0);
            writeFixture(directory.resolve("mixed.json"), mixed.snapshot());
        }
        System.out.println("PASSED " + passed + " pure FrameStatistics regression cases");
    }

    private static FrameStatistics fresh(int capacity, double refresh) {
        FrameStatistics result = new FrameStatistics(capacity); result.reset(refresh); return result;
    }
    private static FrameStatistics.Snapshot overflowFixture() {
        FrameStatistics stats = fresh(2, 60);
        for (long duration : new long[] {1, 2, 99, 100}) stats.record(duration, false, 10, 0);
        return stats.snapshot();
    }
    private static void writeFixture(Path path, FrameStatistics.Snapshot sample) throws IOException {
        try (Writer writer = Files.newBufferedWriter(path, StandardCharsets.UTF_8)) {
            sample.writeJson(writer, true);
        }
    }
    private static void quantiles(FrameStatistics.Snapshot sample, long p50, long p95,
            long p99, long maximum) {
        FrameStatistics.Quantiles values = sample.quantiles();
        equal(values.p50.longValue(), p50, "p50");
        equal(values.p95.longValue(), p95, "p95");
        equal(values.p99.longValue(), p99, "p99");
        equal(values.maximum.longValue(), maximum, "retained maximum");
    }
    private static void partitions(FrameStatistics.Snapshot sample) {
        equal(sample.observedReports, sample.firstDraws + sample.invalidDurations + sample.observedFrames,
                "received report partition");
        equal(sample.observedFrames, sample.retainedFrames() + sample.overflowFrames, "retention partition");
        equal(sample.observedFrames, sample.reportedDeadlineFrames + sample.refreshEstimateFrames
                + sample.unavailableBudgetFrames, "budget partition");
        check(sample.atOrOverReportedDeadline <= sample.reportedDeadlineFrames, "deadline exceedance bound");
        check(sample.atOrOverRefreshEstimate <= sample.refreshEstimateFrames, "estimate exceedance bound");
    }
    private static void equal(long actual, long expected, String label) {
        check(actual == expected, label + ": expected " + expected + ", got " + actual);
    }
    private static void check(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }
    private interface Check { void perform() throws Exception; }
    private static void run(String name, Check test) throws Exception {
        try { test.perform(); }
        catch (Exception | AssertionError failure) {
            System.err.println("FAIL " + name); throw failure;
        }
        passed++;
        System.out.println("PASS " + name);
    }
    private static final class CountingWriter extends Writer {
        long characters;
        int largestChunk;
        @Override public void write(char[] value, int offset, int length) {
            characters += length; largestChunk = Math.max(largestChunk, length);
        }
        @Override public void flush() { }
        @Override public void close() { }
    }
}

