package com.salehalayed.orbitatelier;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.DialogInterface;
import android.content.pm.ApplicationInfo;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Insets;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.os.Build;
import android.os.Bundle;
import android.os.SystemClock;
import android.util.TypedValue;
import android.view.Choreographer;
import android.view.Gravity;
import android.view.HapticFeedbackConstants;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import com.salehalayed.orbitatelier.dev.R;
import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import static com.salehalayed.orbitatelier.OrbitCore.*;
import static com.salehalayed.orbitatelier.OrbitBoard.*;

/** Offline native Android surface. All game mutation happens on the activity's main thread. */
@SuppressWarnings("deprecation") // Compatibility paths and explicit announcements remain supported on API 26+.
public final class OrbitActivity extends Activity {
    private GameModel model;
    private SaveStore store;
    private OrbitBoard board;
    private ScrollView scroll;
    private FrameLayout widthContainer;
    private LinearLayout column, controls, noticePanel;
    private TextView chapter, title, note, progress, preview, angleLabel, powerLabel, status, saveNotice;
    private SeekBar angleSeek, powerSeek;
    private GameModel.Phase visiblePhase;
    private boolean active, frameQueued, destroyed, setupComplete, writeBlocked;
    private long lastFrameNanos, lastUiMillis, lastSaveMillis;
    private double accumulatedSeconds;
    private String startupNotice = "", currentSaveError = "";
    private OrbitSound sound;
    private OrbitFrameMetrics metrics;
    private RewardedCosmetic reward;
    private AlertDialog rewardDialog;
    private TextView rewardPanelStatus;
    private CheckBox rewardPermission, rewardPalette;
    private Button rewardOffer;
    private boolean deniedRewardFixture, updatingRewardPanel;
    private final List<AlertDialog> openDialogs = new ArrayList<>();
    private final ExecutorService saveExecutor = Executors.newSingleThreadExecutor(r -> {
        Thread thread = new Thread(r, "OrbitLocalSave"); thread.setDaemon(true); return thread;
    });
    private final Object saveOrder = new Object();
    private volatile long latestSaveRevision;

    private final Choreographer.FrameCallback frame = this::drawFrame;

    @Override public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        configureWindow();
        store = new SaveStore(new File(getFilesDir(), "orbit-saves"));
        SaveStore.LoadResult loaded = store.load();
        model = new GameModel(loaded.snapshot);
        startupNotice = loaded.message; writeBlocked = loaded.writeBlocked;
        boolean debuggable = (getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0;
        boolean requested = getIntent().getBooleanExtra("orbit.qa.rewardedMock", false);
        reward = new RewardedCosmetic(debuggable, requested, debuggable && requested
                ? new LocalRewardInventory(new File(getFilesDir(), "orbit-local-test-cosmetics")) : null);
        deniedRewardFixture = getIntent().getBooleanExtra("orbit.qa.rewardedDenied", false);
        if (deniedRewardFixture) reward.setPermission(RewardedCosmetic.Permission.DECLINED);
        reward.setAvailable(!getIntent().getBooleanExtra("orbit.qa.rewardedOffline", false));
        sound = new OrbitSound(this);
        buildScreen();
        setupComplete = true;
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::handleBack);
        }
        metrics = OrbitFrameMetrics.startIfRequested(this);
        refresh(true);
        if (!model.onboarded) scroll.post(() -> showInstructions(true));
    }

    @SuppressWarnings("deprecation") private void configureWindow() {
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller != null) controller.setSystemBarsAppearance(0,
                    WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS);
        } else {
            getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        }
    }

    private void buildScreen() {
        scroll = new ScrollView(this);
        scroll.setBackgroundColor(INK); scroll.setFillViewport(true); scroll.setClipToPadding(true);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOnApplyWindowInsetsListener((view, insets) -> {
            int left, top, right, bottom;
            if (Build.VERSION.SDK_INT >= 30) {
                Insets safe = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                left = safe.left; top = safe.top; right = safe.right; bottom = safe.bottom;
            } else {
                left = insets.getSystemWindowInsetLeft(); top = insets.getSystemWindowInsetTop();
                right = insets.getSystemWindowInsetRight(); bottom = insets.getSystemWindowInsetBottom();
                if (Build.VERSION.SDK_INT >= 28 && insets.getDisplayCutout() != null) {
                    left = Math.max(left, insets.getDisplayCutout().getSafeInsetLeft());
                    top = Math.max(top, insets.getDisplayCutout().getSafeInsetTop());
                    right = Math.max(right, insets.getDisplayCutout().getSafeInsetRight());
                    bottom = Math.max(bottom, insets.getDisplayCutout().getSafeInsetBottom());
                }
            }
            view.setPadding(left, top, right, bottom);
            view.post(this::updateMeasuredLayout);
            return insets;
        });
        widthContainer = new FrameLayout(this);
        column = vertical(); column.setPadding(dp(20), dp(16), dp(20), dp(24));
        FrameLayout.LayoutParams centered = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        widthContainer.addView(column, centered);
        scroll.addView(widthContainer, new ScrollView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        widthContainer.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) -> updateMeasuredLayout());
        scroll.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) -> updateMeasuredLayout());
        setContentView(scroll); scroll.requestApplyInsets();

        TextView brand = text("ORBIT ATELIER", 12, MINT, Typeface.MONOSPACE);
        brand.setLetterSpacing(.2f); column.addView(brand, space(0, 0, 0, 12));
        LinearLayout nav = new LinearLayout(this);
        boolean stackedNav = getResources().getConfiguration().fontScale > 1.3f;
        nav.setOrientation(stackedNav ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
        Button atlas = button("The atlas", false, R.id.atlas, this::showAtlas);
        Button settings = button("Your observatory", false, R.id.settings, this::showSettings);
        if (stackedNav) { nav.addView(atlas, space(0, 0, 0, 8)); nav.addView(settings, space(0, 0, 0, 0)); }
        else {
            LinearLayout.LayoutParams first = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1);
            first.setMarginEnd(dp(8)); nav.addView(atlas, first);
            nav.addView(settings, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1));
        }
        column.addView(nav, space(0, 0, 0, 22));

        noticePanel = vertical(); noticePanel.setPadding(dp(14), dp(12), dp(14), dp(12));
        noticePanel.setBackground(round(PANEL, CORAL, 16));
        saveNotice = text("", 14, CREAM, Typeface.DEFAULT); saveNotice.setId(R.id.save_notice);
        saveNotice.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        noticePanel.addView(saveNotice);
        Button retrySave = button("Try saving again", false, View.NO_ID, () -> persist(true));
        noticePanel.addView(retrySave, space(0, 8, 0, 0));
        retrySave.setVisibility(writeBlocked ? View.GONE : View.VISIBLE);
        column.addView(noticePanel, space(0, 0, 0, 18));

        chapter = text("", 12, MINT, Typeface.MONOSPACE); chapter.setLetterSpacing(.12f);
        title = text("", 29, CREAM, Typeface.create("serif", Typeface.NORMAL));
        title.setId(R.id.stage_title); heading(title);
        note = text("", 15, Color.rgb(179, 193, 194), Typeface.DEFAULT);
        progress = text("", 13, MINT, Typeface.DEFAULT);
        column.addView(chapter, space(0, 0, 0, 5));
        column.addView(title, space(0, 0, 0, 6));
        column.addView(note, space(0, 0, 0, 8));
        column.addView(progress, space(0, 0, 0, 12));
        board = new OrbitBoard(this, model, (finished, launched) -> {
            refreshAiming();
            if (finished) {
                persist(false);
                if (launched) { cue(OrbitSound.LAUNCH); haptic(HapticFeedbackConstants.CONFIRM); refresh(true); startFrames(); }
            }
        });
        board.setRoseTrailEnabled(reward.roseEnabled());
        column.addView(board, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(260)));
        controls = vertical(); controls.setPadding(dp(16), dp(18), dp(16), dp(16));
        controls.setBackground(round(PANEL, alpha(MINT, .26), 20));
        column.addView(controls, space(0, 14, 0, 0));
        TextView footer = text("24 handcrafted orbits · No lives to lose", 12, Color.rgb(179, 193, 194), Typeface.DEFAULT);
        footer.setGravity(Gravity.CENTER); column.addView(footer, space(0, 18, 0, 0));
        scroll.post(this::updateMeasuredLayout);
    }

    private int safeWidth() {
        return scroll == null ? 0 : ViewportSizing.contentExtent(scroll.getWidth(), scroll.getPaddingLeft(), scroll.getPaddingRight());
    }

    private int safeHeight() {
        return scroll == null ? 0 : ViewportSizing.contentExtent(scroll.getHeight(), scroll.getPaddingTop(), scroll.getPaddingBottom());
    }

    private void updateMeasuredLayout() {
        if (destroyed || column == null || widthContainer == null) return;
        // The ScrollView already removes system/cutout padding when measuring its child.
        // Bound by both measured parents; never subtract the safe insets twice.
        int available = Math.min(safeWidth(), ViewportSizing.contentExtent(widthContainer.getWidth(),
                widthContainer.getPaddingLeft(), widthContainer.getPaddingRight()));
        if (available <= 0) return;
        int width = ViewportSizing.columnWidth(available, 0, 0, dp(680));
        ViewGroup.LayoutParams layout = column.getLayoutParams();
        if (layout.width != width) { layout.width = width; column.setLayoutParams(layout); }
        if (board != null) {
            int innerWidth = ViewportSizing.contentExtent(width, column.getPaddingLeft(), column.getPaddingRight());
            int height = ViewportSizing.boardHeight(innerWidth, safeHeight(), getResources().getDisplayMetrics().density);
            ViewGroup.LayoutParams boardLayout = board.getLayoutParams();
            if (height > 0 && boardLayout.height != height) { boardLayout.height = height; board.setLayoutParams(boardLayout); }
        }
        for (AlertDialog dialog : new ArrayList<>(openDialogs)) sizeDialog(dialog);
    }

    private void sizeDialog(AlertDialog dialog) {
        if (dialog.getWindow() == null) return;
        int width = ViewportSizing.dialogWidth(safeWidth(), dp(28), dp(620));
        int height = ViewportSizing.dialogHeight(safeHeight(), dp(48), dp(240));
        if (width > 0 && height > 0 && (dialog.getWindow().getAttributes().width != width
                || dialog.getWindow().getAttributes().height != height)) dialog.getWindow().setLayout(width, height);
    }

    private void refresh(boolean rebuild) {
        if (destroyed) return;
        Stage stage = model.stage();
        replaceText(chapter, String.format(Locale.ROOT, "%02d / %s", model.stageIndex + 1, stage.chapter.toUpperCase(Locale.ROOT)));
        replaceText(title, stage.title); replaceText(note, stage.note);
        int sparks = model.engine == null ? 0 : model.engine.state.collected.size();
        replaceText(progress, sparks + " of 3 sparks  ·  " + model.totalMedals() + " medals collected");
        if (rebuild || visiblePhase != model.phase) rebuildControls();
        refreshAiming(); refreshSaveNotice(); board.syncAccessibility(); board.invalidate();
    }

    private void rebuildControls() {
        visiblePhase = model.phase; controls.removeAllViews();
        angleSeek = null; powerSeek = null; angleLabel = null; powerLabel = null; preview = null; status = null;
        switch (model.phase) {
            case READY:
                TextView aimHeading = text("Sketch your route", 22, CREAM, Typeface.SERIF); heading(aimHeading);
                controls.addView(aimHeading, space(0, 0, 0, 8));
                preview = text("", 14, Color.rgb(191, 209, 205), Typeface.DEFAULT); preview.setId(R.id.preview_summary);
                controls.addView(preview, space(0, 0, 0, 12));
                Button guide = button("Align route guide", false, R.id.route_guide, () -> {
                    board.cancelGesture(); model.guide(); refreshAiming(); board.syncAccessibility();
                    persist(false); haptic(HapticFeedbackConstants.CLOCK_TICK);
                    preview.announceForAccessibility(predictionText());
                });
                controls.addView(guide, space(0, 0, 0, 12));
                angleLabel = text("", 14, CREAM, Typeface.DEFAULT); controls.addView(angleLabel);
                angleSeek = slider(3600, R.id.angle_slider, "Launch angle", value -> {
                    model.setAngle(value / 10.0 - 180); refreshAiming(); board.invalidate();
                });
                angleLabel.setLabelFor(R.id.angle_slider); controls.addView(angleSeek, space(0, 0, 0, 4));
                powerLabel = text("", 14, CREAM, Typeface.DEFAULT); controls.addView(powerLabel);
                powerSeek = slider(1900, R.id.power_slider, "Launch power", value -> {
                    model.setPower(70 + value / 10.0); refreshAiming(); board.invalidate();
                });
                powerLabel.setLabelFor(R.id.power_slider); controls.addView(powerSeek, space(0, 0, 0, 12));
                controls.addView(button("Launch", true, R.id.launch, () -> {
                    board.cancelGesture(); model.launch(); cue(OrbitSound.LAUNCH);
                    haptic(HapticFeedbackConstants.CONFIRM); persist(false); refresh(true); startFrames();
                }));
                break;
            case FLYING:
                status = text("In flight", 22, CREAM, Typeface.SERIF); heading(status);
                controls.addView(status, space(0, 0, 0, 8));
                controls.addView(text("The light is on its way. Pause whenever you need.", 15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 14));
                controls.addView(button("Pause flight", true, R.id.pause, () -> pauseForInterruption(true)));
                break;
            case PAUSED:
                status = text("Your orbit can wait.", 23, CREAM, Typeface.SERIF); heading(status);
                controls.addView(status, space(0, 0, 0, 8));
                controls.addView(text("Continue from this exact point when you are ready.", 15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 14));
                controls.addView(button("Continue flight", true, R.id.resume, () -> {
                    model.resume(); persist(false); refresh(true); startFrames();
                }), space(0, 0, 0, 8));
                controls.addView(button("Return to launch", false, R.id.retry, this::retry));
                break;
            case WON:
                status = text("Light, delivered.", 25, CREAM, Typeface.SERIF); heading(status);
                controls.addView(status, space(0, 0, 0, 10));
                int medals = model.engine == null ? model.medals[model.stageIndex] : model.engine.medal();
                TextView earned = text(medals + " of 3 medals", 20, MINT, Typeface.SERIF);
                controls.addView(earned, space(0, 0, 0, 8));
                controls.addView(text(String.format(Locale.ROOT, "%d sparks · %.1f seconds\nDock for one medal. All sparks for two. All sparks within %.1f seconds for three.",
                        model.engine == null ? 0 : model.engine.state.collected.size(),
                        model.engine == null ? 0 : model.engine.state.elapsed, model.stage().parTime), 14, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 16));
                boolean finalStage = model.stageIndex == Stages.ALL.size() - 1;
                controls.addView(button(finalStage ? "View your constellation" : "Next stage", true, R.id.next_stage, () -> {
                    if (model.stageIndex == Stages.ALL.size() - 1) showAtlas();
                    else { model.next(); persist(false); refresh(true); scroll.smoothScrollTo(0, 0); }
                }), space(0, 0, 0, 8));
                controls.addView(button("Sketch another route", false, R.id.retry, this::retry));
                break;
            case LOST:
                status = text("Another possible orbit.", 23, CREAM, Typeface.SERIF); heading(status);
                controls.addView(status, space(0, 0, 0, 8));
                controls.addView(text("Adjust your angle or power. The route guide is always here when you need it.", 15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 16));
                controls.addView(button("Try again", true, R.id.retry, this::retry));
                break;
        }
    }

    private interface ProgressAction { void set(int value); }
    private SeekBar slider(int maximum, int id, String label, ProgressAction action) {
        SeekBar seek = new SeekBar(this); seek.setId(id); seek.setMax(maximum);
        seek.setContentDescription(label); seek.setMinimumHeight(dp(56)); seek.setKeyProgressIncrement(10);
        seek.setPadding(dp(8), dp(8), dp(8), dp(8));
        seek.setProgressTintList(ColorStateList.valueOf(MINT)); seek.setThumbTintList(ColorStateList.valueOf(MINT));
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar bar, int value, boolean fromUser) {
                if (fromUser) action.set(value);
            }
            @Override public void onStartTrackingTouch(SeekBar bar) { board.cancelGesture(); }
            @Override public void onStopTrackingTouch(SeekBar bar) { persist(false); board.syncAccessibility(); }
        });
        return seek;
    }

    private void refreshAiming() {
        if (model.canAim()) {
            if (angleLabel != null) angleLabel.setText(String.format(Locale.ROOT, "Angle  %.1f°", model.angle));
            if (powerLabel != null) powerLabel.setText(String.format(Locale.ROOT, "Power  %.1f", model.power));
            if (angleSeek != null) {
                angleSeek.setProgress((int) Math.round((model.angle + 180) * 10));
                if (Build.VERSION.SDK_INT >= 30) angleSeek.setStateDescription(String.format(Locale.ROOT, "%.1f degrees", model.angle));
                else angleSeek.setContentDescription(String.format(Locale.ROOT, "Launch angle, %.1f degrees", model.angle));
            }
            if (powerSeek != null) {
                powerSeek.setProgress((int) Math.round((model.power - 70) * 10));
                if (Build.VERSION.SDK_INT >= 30) powerSeek.setStateDescription(String.format(Locale.ROOT, "%.1f", model.power));
                else powerSeek.setContentDescription(String.format(Locale.ROOT, "Launch power, %.1f", model.power));
            }
            if (preview != null) preview.setText(predictionText());
        }
        board.invalidate();
    }

    private String predictionText() {
        if (model.prediction == null) return "Adjust Angle and Power, or align the route guide.";
        FlightState predicted = model.prediction.finalState;
        if (predicted.status == Status.DOCKED) return String.format(Locale.ROOT,
                "Preview reaches the dock with %d of 3 sparks in %.1f seconds.", predicted.collected.size(), predicted.elapsed);
        return "Preview misses a safe dock, collecting " + predicted.collected.size() + " of 3 sparks. Adjust Angle or Power.";
    }

    private void retry() {
        cancelLocalReward();
        stopFrames(); board.cancelGesture(); sound.stop(); model.retry(); persist(false); refresh(true);
    }

    private void startFrames() {
        if (!active || destroyed || model.phase != GameModel.Phase.FLYING || frameQueued) return;
        lastFrameNanos = 0; accumulatedSeconds = 0; frameQueued = true;
        lastSaveMillis = SystemClock.elapsedRealtime(); Choreographer.getInstance().postFrameCallback(frame);
    }
    private void stopFrames() {
        Choreographer.getInstance().removeFrameCallback(frame);
        frameQueued = false; lastFrameNanos = 0; accumulatedSeconds = 0;
    }
    private void drawFrame(long nanos) {
        frameQueued = false;
        if (!active || destroyed || model.phase != GameModel.Phase.FLYING) { lastFrameNanos = 0; return; }
        if (lastFrameNanos != 0) {
            double delta = Math.max(0, (nanos - lastFrameNanos) / 1_000_000_000.0);
            if (delta > .25) { pauseForInterruption(false); return; }
            accumulatedSeconds = Math.min(accumulatedSeconds + delta, 4.0 / 60.0);
            int ticks = 0;
            while (accumulatedSeconds >= 1.0 / 60.0 && ticks++ < 4 && model.phase == GameModel.Phase.FLYING) {
                GameModel.Event event = model.tick(); accumulatedSeconds -= 1.0 / 60.0;
                if (event == GameModel.Event.SPARK) { cue(OrbitSound.SPARK); haptic(HapticFeedbackConstants.CLOCK_TICK); board.syncAccessibility(); }
                else if (event == GameModel.Event.DOCK) {
                    cue(OrbitSound.DOCK); haptic(HapticFeedbackConstants.CONFIRM); persist(false); refresh(true);
                    controls.announceForAccessibility("Docked. " + model.engine.medal() + " medals. "
                            + (model.stageIndex + 1 == Stages.ALL.size() ? "Your constellation is complete." : "Next stage unlocked."));
                } else if (event == GameModel.Event.LOST) {
                    cue(OrbitSound.LOST); haptic(HapticFeedbackConstants.REJECT); persist(false); refresh(true);
                    controls.announceForAccessibility("Flight ended. Try again to adjust your course.");
                }
            }
        }
        lastFrameNanos = nanos; board.invalidate();
        long now = SystemClock.elapsedRealtime();
        if (now - lastUiMillis >= 250) { lastUiMillis = now; refresh(false); }
        if (now - lastSaveMillis >= 1000 && model.phase == GameModel.Phase.FLYING) { lastSaveMillis = now; persist(false); }
        if (model.phase == GameModel.Phase.FLYING) { frameQueued = true; Choreographer.getInstance().postFrameCallback(frame); }
        else { lastFrameNanos = 0; accumulatedSeconds = 0; }
    }

    private void pauseForInterruption(boolean announce) {
        if (!setupComplete) return;
        boolean wasFlying = model.phase == GameModel.Phase.FLYING;
        stopFrames(); board.cancelGesture(); model.pause(); sound.stop();
        persist(true); refresh(wasFlying);
        if (announce && wasFlying) controls.announceForAccessibility("Flight paused. Continue when you are ready.");
    }

    /** Revision checks ensure an older queued snapshot cannot overwrite a newer paused lifecycle save. */
    private void persist(boolean blocking) {
        if (store == null || model == null || destroyed) return;
        if (writeBlocked) { refreshSaveNotice(); return; }
        final GameModel.Snapshot snapshot = model.snapshot();
        final long revision = ++latestSaveRevision;
        Runnable work = () -> {
            boolean success;
            String error;
            synchronized (saveOrder) {
                if (revision != latestSaveRevision) return;
                success = store.save(snapshot); error = success ? "" : store.lastError();
            }
            Runnable update = () -> {
                if (!destroyed && revision == latestSaveRevision) {
                    currentSaveError = error; refreshSaveNotice();
                }
            };
            if (blocking) update.run(); else runOnUiThread(update);
        };
        if (blocking) work.run(); else saveExecutor.execute(work);
    }

    private void refreshSaveNotice() {
        if (noticePanel == null) return;
        String message = currentSaveError.isEmpty() ? startupNotice : currentSaveError;
        noticePanel.setVisibility(message.isEmpty() ? View.GONE : View.VISIBLE);
        if (!message.isEmpty()) saveNotice.setText(message);
    }

    private void showAtlas() {
        pauseForInterruption(false);
        LinearLayout body = dialogColumn();
        TextView heading = text("An atlas of small journeys", 28, CREAM, Typeface.SERIF); heading(heading); body.addView(heading, space(0, 0, 0, 10));
        body.addView(text(model.completed() + " of 24 safe arrivals · " + model.totalMedals() + " medals", 15, MINT, Typeface.DEFAULT), space(0, 0, 0, 12));
        body.addView(text(model.completed() == 24 ? "Your constellation is complete. Return to any stage and sketch another path."
                : "A safe arrival opens the next orbit. Sparks and medals are yours to chase, at your own pace.", 15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 12));
        AlertDialog[] dialog = new AlertDialog[1];
        String previousChapter = "";
        for (Stage stage : Stages.ALL) {
            if (!stage.chapter.equals(previousChapter)) {
                TextView label = text(stage.chapter.toUpperCase(Locale.ROOT), 13, MINT, Typeface.MONOSPACE); heading(label);
                body.addView(label, space(0, 18, 0, 10)); previousChapter = stage.chapter;
            }
            boolean unlocked = stage.id <= model.unlocked();
            String copy = String.format(Locale.ROOT, "%02d  %s\n%s", stage.id + 1, stage.title,
                    unlocked ? model.medals[stage.id] + " medals · " + stage.note : "Complete the previous stage to unlock");
            Button pick = button(copy, stage.id == model.stageIndex, View.NO_ID, () -> {
                model.selectStage(stage.id); persist(false); refresh(true); dialog[0].dismiss(); scroll.scrollTo(0, 0);
            });
            pick.setGravity(Gravity.START | Gravity.CENTER_VERTICAL); pick.setTag("stage_" + stage.id);
            pick.setContentDescription("Stage " + (stage.id + 1) + ", " + stage.title + ", "
                    + (unlocked ? model.medals[stage.id] + " medals" : "locked; complete the previous stage"));
            pick.setEnabled(unlocked); body.addView(pick, space(0, 0, 0, 10));
        }
        dialog[0] = showDialog("The atlas", body, "Done", null);
    }

    private void showSettings() {
        pauseForInterruption(false);
        LinearLayout body = dialogColumn();
        TextView title = text("Make it your own", 27, CREAM, Typeface.SERIF); heading(title); body.addView(title, space(0, 0, 0, 14));
        body.addView(check("Sound effects", model.settings.sound, value -> { model.settings.sound = value; if (!value) sound.stop(); persist(false); }), space(0, 0, 0, 8));
        body.addView(check("Haptics", model.settings.haptics, value -> { model.settings.haptics = value; persist(false); }), space(0, 0, 0, 8));
        body.addView(check("Calmer visuals", model.settings.reduceMotion, value -> { model.settings.reduceMotion = value; board.invalidate(); persist(false); }), space(0, 0, 0, 8));
        body.addView(check("Stronger field lines", model.settings.highContrast, value -> { model.settings.highContrast = value; board.invalidate(); persist(false); }), space(0, 0, 0, 10));
        body.addView(text("Calmer visuals removes decorative trails and glows. The system’s animation setting is respected too. The craft and gravity fields still move during flight. Native Angle, Power and Route guide controls let you play without dragging.", 14, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 20));
        if (reward.isTestMode()) addLocalRewardSettings(body);
        body.addView(button("How to play", false, View.NO_ID, () -> showInstructions(false)), space(0, 0, 0, 10));
        body.addView(button("Privacy and local saves", false, View.NO_ID, this::showPrivacy), space(0, 0, 0, 18));
        Button reset = button("Reset progress", false, View.NO_ID, () -> new AlertDialog.Builder(this)
                .setTitle("Reset all stage progress and medals?")
                .setMessage("This removes the current flight and medals. Your sound and accessibility preferences stay. There is no undo.")
                .setNegativeButton("Keep my progress", null)
                .setPositiveButton("Reset progress", (dialog, which) -> {
                    cancelLocalReward();
                    stopFrames(); model.resetProgress(); persist(true); refresh(true);
                    controls.announceForAccessibility("Stage progress reset. Your preferences were kept.");
                }).show());
        reset.setTextColor(CORAL); reset.setEnabled(!writeBlocked); body.addView(reset, space(0, 0, 0, 14));
        body.addView(text("Orbit Atelier · 0.1\n24 handcrafted orbits, entirely offline.", 12, Color.rgb(179, 193, 194), Typeface.DEFAULT));
        showDialog("Your observatory", body, "Done", null);
    }

    private void addLocalRewardSettings(LinearLayout body) {
        TextView heading = text("Rose comet trail", 22, CREAM, Typeface.SERIF); heading(heading);
        body.addView(heading, space(0, 0, 0, 8));
        body.addView(text("LOCAL TEST PREVIEW · No advert or network request. This optional preview unlocks a decorative palette on this device. All stages, guides and retries stay available without it.",
                14, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 10));
        rewardPermission = check("Allow the local preview", reward.permission() == RewardedCosmetic.Permission.ALLOWED, allowed -> {
            if (updatingRewardPanel) return;
            reward.setPermission(allowed ? RewardedCosmetic.Permission.ALLOWED : RewardedCosmetic.Permission.DECLINED);
            refreshRewardPanel();
        });
        rewardPermission.setId(R.id.reward_permission);
        rewardPermission.setEnabled(!deniedRewardFixture && !reward.inventoryBlocked());
        body.addView(rewardPermission, space(0, 0, 0, 8));
        rewardPanelStatus = text("", 14, MINT, Typeface.DEFAULT);
        rewardPanelStatus.setId(R.id.reward_status);
        rewardPanelStatus.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        body.addView(rewardPanelStatus, space(0, 0, 0, 10));
        rewardOffer = button("Open local preview", false, R.id.reward_offer, this::showLocalRewardPreview);
        body.addView(rewardOffer, space(0, 0, 0, 8));
        rewardPalette = check("Use Rose trail", reward.roseEnabled(), enabled -> {
            if (updatingRewardPanel) return;
            reward.setRoseEnabled(enabled); refreshRewardPanel();
        });
        rewardPalette.setId(R.id.reward_palette); body.addView(rewardPalette, space(0, 0, 0, 20));
        refreshRewardPanel();
    }

    private void refreshRewardPanel() {
        if (reward == null || destroyed) return;
        if (board != null) board.setRoseTrailEnabled(reward.roseEnabled());
        if (rewardPanelStatus == null) return;
        updatingRewardPanel = true;
        try {
            String message;
            if (!reward.error().isEmpty()) message = reward.error();
            else if (reward.owned()) message = "Rose trail is unlocked locally. Calmer visuals still removes decorative trails.";
            else if (!reward.available()) message = "Offline test fixture: the preview is unavailable. Every stage still works.";
            else if (reward.permission() != RewardedCosmetic.Permission.ALLOWED) message = "The preview is off until you allow it. You can keep playing without a reward.";
            else message = "Ready for an optional local preview. Nothing is earned until you complete it.";
            rewardPanelStatus.setText(message);
            rewardPermission.setChecked(reward.permission() == RewardedCosmetic.Permission.ALLOWED);
            rewardOffer.setEnabled(reward.canOffer());
            rewardPalette.setEnabled(reward.owned() && !reward.inventoryBlocked());
            rewardPalette.setChecked(reward.roseEnabled());
        } finally { updatingRewardPanel = false; }
    }

    private void showLocalRewardPreview() {
        pauseForInterruption(false);
        final RewardedCosmetic.Token token = reward.begin();
        if (token == null || !reward.loaded(token) || !reward.present(token)) { refreshRewardPanel(); return; }
        LinearLayout body = dialogColumn();
        TextView heading = text("A little rose light.", 27, CREAM, Typeface.SERIF); heading(heading);
        body.addView(heading, space(0, 0, 0, 14));
        TextView copy = text("This is a local test preview, not an advertisement. Complete it to unlock the Rose comet trail. Closing or leaving before completion grants nothing. Your paused flight stays exactly where it was.",
                16, CREAM, Typeface.DEFAULT);
        body.addView(copy, space(0, 0, 0, 16));
        TextView result = text("", 15, MINT, Typeface.DEFAULT); result.setId(R.id.reward_preview_status);
        result.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        Button complete = button("Complete local preview", true, R.id.reward_complete, () -> {});
        complete.setOnClickListener(ignored -> {
            if (reward.earned(token)) {
                result.setText("Rose trail unlocked. Close the preview when you are ready; your game will stay paused.");
                complete.setEnabled(false);
            } else result.setText(reward.error().isEmpty() ? "This preview is no longer active. Close it and start again when ready." : reward.error());
            refreshRewardPanel();
        });
        body.addView(complete, space(0, 0, 0, 12)); body.addView(result);
        AlertDialog dialog = showDialog("Local reward preview", body, "Close preview", null);
        rewardDialog = dialog;
        dialog.getButton(DialogInterface.BUTTON_POSITIVE).setId(R.id.reward_close);
        dialog.setOnDismissListener(ignored -> {
            openDialogs.remove(dialog);
            reward.dismiss(token); // A stale dialog cannot cancel a later preview.
            if (rewardDialog == dialog) rewardDialog = null;
            refreshRewardPanel();
        });
        refreshRewardPanel();
    }

    private void cancelLocalReward() {
        if (reward != null) reward.cancel();
        if (rewardDialog != null) { AlertDialog old = rewardDialog; rewardDialog = null; old.dismiss(); }
        refreshRewardPanel();
    }

    private interface BooleanAction { void set(boolean value); }
    private CheckBox check(String title, boolean value, BooleanAction action) {
        CheckBox check = new CheckBox(this); check.setText(title); check.setChecked(value);
        check.setTextSize(TypedValue.COMPLEX_UNIT_SP, 16); check.setTextColor(CREAM); check.setMinHeight(dp(56));
        check.setPadding(dp(8), dp(10), dp(8), dp(10));
        check.setButtonTintList(ColorStateList.valueOf(MINT));
        check.setOnCheckedChangeListener((button, checked) -> action.set(checked)); return check;
    }

    private void showInstructions(boolean firstRun) {
        pauseForInterruption(false);
        LinearLayout body = dialogColumn();
        TextView title = text("Sketch a path through gravity.", 30, CREAM, Typeface.SERIF); heading(title);
        body.addView(title, space(0, 0, 0, 18));
        instruction(body, "01", "Pull back. Let go.", "Touch near the tiny craft and pull opposite the direction you want to fly. The dotted line previews the exact route. Release to launch. Returning close to the craft cancels the launch.");
        instruction(body, "02", "Borrow a little gravity.", "Ringed worlds pull your craft. Stay clear of their solid cores. Moving fields begin from the same phase every time you launch, so you can learn each route.");
        instruction(body, "03", "Bring the light home.", "The open mint ring is your dock. A safe arrival opens the next stage, even if you miss every spark. Collect all sparks for a second medal and finish within the stage’s time for a third.");
        instruction(body, "04", "There is always another way.", "Angle and Power let you aim with accessible controls. Route guide aligns a safe course whenever you need one. Retry freely. Leaving the app pauses and saves your flight, ready for an explicit Continue.");
        AlertDialog dialog = showDialog(firstRun ? "Welcome to Orbit Atelier" : "How to play", body,
                firstRun ? "Begin orbit" : "Done", (d, which) -> {
                    if (firstRun) { model.onboarded = true; persist(true); }
                });
        dialog.setCancelable(!firstRun); dialog.setCanceledOnTouchOutside(!firstRun);
        if (firstRun) dialog.getButton(DialogInterface.BUTTON_POSITIVE).setId(R.id.onboarding_begin);
    }

    private void instruction(LinearLayout body, String number, String title, String copy) {
        body.addView(text(number, 12, MINT, Typeface.MONOSPACE), space(0, 0, 0, 5));
        TextView heading = text(title, 21, CREAM, Typeface.SERIF); heading(heading); body.addView(heading, space(0, 0, 0, 7));
        body.addView(text(copy, 15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 22));
    }

    private void showPrivacy() {
        LinearLayout body = dialogColumn();
        TextView heading = text("A private little universe", 28, CREAM, Typeface.SERIF); heading(heading); body.addView(heading, space(0, 0, 0, 18));
        body.addView(text("This version works offline. It includes no accounts, live advertising, analytics, tracking, purchases or third-party services.", 16, CREAM, Typeface.DEFAULT), space(0, 0, 0, 18));
        body.addView(text("Progress, the paused flight and preferences stay in this app’s private storage. A previous valid save is retained for recovery. If a file cannot be read, its original bytes are preserved before a replacement is allowed. A save from a newer version blocks writes to protect it.", 15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 0, 0, 18));
        body.addView(text("Reset progress clears the current flight and medals while keeping preferences. The previous save and any protected recovery files may remain until Android clears app data or the app is uninstalled. System backup is disabled for this version.", 15, Color.rgb(191, 209, 205), Typeface.DEFAULT));
        if (reward.isTestMode()) body.addView(text("This debug test launch also offers an optional local Rose trail preview. Its earned palette and display preference are stored separately on this device and survive Reset progress. No advertising, consent service or network provider is connected. Clearing app data or uninstalling removes the local test inventory.",
                15, Color.rgb(191, 209, 205), Typeface.DEFAULT), space(0, 18, 0, 0));
        showDialog("Privacy and local saves", body, "Done", null);
    }

    private AlertDialog showDialog(String title, LinearLayout body, String action, DialogInterface.OnClickListener listener) {
        ScrollView contents = new ScrollView(this); contents.setFillViewport(false); contents.addView(body);
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle(title).setView(contents).setPositiveButton(action, listener).create();
        openDialogs.add(dialog);
        dialog.setOnDismissListener(ignored -> openDialogs.remove(dialog));
        dialog.setOnShowListener(ignored -> {
            Button done = dialog.getButton(DialogInterface.BUTTON_POSITIVE); done.setTextColor(MINT);
            done.setMinHeight(dp(56)); done.setAllCaps(false);
            if (dialog.getWindow() != null) {
                dialog.getWindow().setBackgroundDrawable(round(INK, alpha(MINT, .3), 22));
                sizeDialog(dialog);
            }
        });
        dialog.show(); return dialog;
    }

    private LinearLayout dialogColumn() { LinearLayout body = vertical(); body.setPadding(dp(22), dp(12), dp(22), dp(20)); return body; }
    private LinearLayout vertical() { LinearLayout layout = new LinearLayout(this); layout.setOrientation(LinearLayout.VERTICAL); return layout; }
    private TextView text(String copy, float size, int color, Typeface face) {
        TextView view = new TextView(this); view.setText(copy); view.setTextSize(TypedValue.COMPLEX_UNIT_SP, size);
        view.setTextColor(color); view.setTypeface(face); view.setIncludeFontPadding(true);
        view.setLineSpacing(dp(2), 1.08f); view.setTextIsSelectable(false); return view;
    }
    private void heading(TextView view) { if (Build.VERSION.SDK_INT >= 28) view.setAccessibilityHeading(true); }
    private void replaceText(TextView view, String value) { if (!value.contentEquals(view.getText())) view.setText(value); }
    private Button button(String copy, boolean primary, int id, Runnable action) {
        Button button = new Button(this); button.setText(copy); button.setAllCaps(false);
        button.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15); button.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        button.setMinHeight(dp(54)); button.setMinimumHeight(dp(54)); button.setMinWidth(dp(48));
        button.setPadding(dp(16), dp(12), dp(16), dp(12)); button.setSingleLine(false);
        button.setTextColor(new ColorStateList(new int[][]{new int[]{-android.R.attr.state_enabled}, new int[]{}},
                new int[]{Color.rgb(137, 153, 155), primary ? INK : CREAM}));
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(alpha(primary ? INK : MINT, .22)),
                round(primary ? MINT : PANEL, primary ? MINT : alpha(MINT, .36), 15), null));
        if (id != View.NO_ID) button.setId(id);
        button.setOnClickListener(ignored -> action.run()); return button;
    }
    private GradientDrawable round(int fill, int stroke, float radius) {
        GradientDrawable drawable = new GradientDrawable(); drawable.setColor(fill); drawable.setCornerRadius(dp(radius));
        drawable.setStroke(dp(1), stroke); return drawable;
    }
    private LinearLayout.LayoutParams space(int start, int top, int end, int bottom) {
        LinearLayout.LayoutParams layout = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        layout.setMargins(dp(start), dp(top), dp(end), dp(bottom)); return layout;
    }
    private int dp(float value) { return Math.round(value * getResources().getDisplayMetrics().density); }
    private void cue(int cue) { if (active && model.settings.sound) sound.play(cue); }
    private void haptic(int kind) {
        if (!active || !model.settings.haptics) return;
        int supported = Build.VERSION.SDK_INT >= 30 ? kind : HapticFeedbackConstants.VIRTUAL_KEY;
        board.performHapticFeedback(supported);
    }

    @Override protected void onResume() {
        super.onResume(); active = true;
        if (reward != null) reward.setSceneActive(true);
        if (setupComplete) { refresh(false); board.invalidate(); refreshRewardPanel(); }
    }
    @Override protected void onPause() {
        if (reward != null) reward.setSceneActive(false);
        cancelLocalReward();
        active = false; pauseForInterruption(false);
        if (metrics != null) metrics.checkpoint("activity_paused");
        super.onPause();
    }
    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (!hasFocus && setupComplete) pauseForInterruption(false);
    }
    @Override protected void onUserLeaveHint() { cancelLocalReward(); pauseForInterruption(false); super.onUserLeaveHint(); }
    @Override public void onBackPressed() { handleBack(); }
    private void handleBack() {
        if (model != null && model.phase == GameModel.Phase.FLYING) pauseForInterruption(true);
        else finish();
    }
    @Override protected void onDestroy() {
        cancelLocalReward();
        stopFrames(); destroyed = true; latestSaveRevision++;
        saveExecutor.shutdown(); if (sound != null) sound.close(); if (metrics != null) metrics.close();
        super.onDestroy();
    }
}
