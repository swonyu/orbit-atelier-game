package com.salehalayed.orbitatelier;

import android.animation.ValueAnimator;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.DashPathEffect;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.os.Build;
import android.view.MotionEvent;
import android.view.View;
import android.view.accessibility.AccessibilityManager;
import android.view.accessibility.AccessibilityNodeInfo;
import com.salehalayed.orbitatelier.dev.R;
import java.util.List;
import java.util.Locale;
import static com.salehalayed.orbitatelier.OrbitCore.*;

/** Original procedural artwork rendered at the actual display scale; no bitmap enlargement. */
public final class OrbitBoard extends View {
    public static final int INK = Color.rgb(6, 17, 27);
    public static final int PANEL = Color.rgb(14, 29, 41);
    public static final int MINT = Color.rgb(156, 227, 204);
    public static final int CREAM = Color.rgb(240, 232, 207);
    public static final int CORAL = Color.rgb(240, 143, 117);
    private static final int ROSE = Color.rgb(229, 154, 189);
    private static final int MUTED = Color.rgb(179, 193, 194);
    public interface Listener { void onAimChanged(boolean finished, boolean launched); }
    private final GameModel model;
    private final Listener listener;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path shape = new Path();
    private final RectF rect = new RectF();
    private final AccessibilityManager accessibility;
    private final DashPathEffect routeDash = new DashPathEffect(new float[]{1, 7}, 0);
    private final DashPathEffect ringDash = new DashPathEffect(new float[]{2, 7}, 0);
    private final DashPathEffect dockDash = new DashPathEffect(new float[]{20, 6}, 0);
    private final DashPathEffect pullDash = new DashPathEffect(new float[]{4, 4}, 0);
    private final Shader background = new LinearGradient(0, 0, 360, 520,
            new int[]{Color.rgb(18, 35, 48), INK, Color.rgb(17, 31, 43)}, null, Shader.TileMode.CLAMP);
    private float scale = 1, originX, originY;
    private int pointer = MotionEvent.INVALID_POINTER_ID;
    private boolean aiming, roseTrailEnabled;
    private GameModel.AimToken gestureToken;
    private long gestureDownTime = Long.MIN_VALUE;
    private long latestAcceptedDownTime = Long.MIN_VALUE;
    private Vec pendingAim;
    private GameModel.AimToken pendingAimToken;
    private long pendingAimDownTime = Long.MIN_VALUE;
    private AimFrame pendingAimFrame;
    private String lastDescription = "";

    /** A callback carries the identity that scheduled it; it never adopts the current gesture. */
    private final class AimFrame implements Runnable {
        private final GameModel.AimToken token;
        private final long downTime;
        AimFrame(GameModel.AimToken token, long downTime) { this.token = token; this.downTime = downTime; }
        @Override public void run() {
            if (pendingAimFrame != this) return;
            pendingAimFrame = null;
            if (token != gestureToken || downTime != gestureDownTime
                    || pendingAimToken != token || pendingAimDownTime != downTime) return;
            Vec point = pendingAim;
            pendingAim = null; pendingAimToken = null; pendingAimDownTime = Long.MIN_VALUE;
            if (aiming && point != null && model.canAim()) {
                model.updateAim(token, point); listener.onAimChanged(false, false); invalidate();
            }
        }
    }

    public OrbitBoard(Context context, GameModel model, Listener listener) {
        super(context);
        this.model = model; this.listener = listener;
        accessibility = (AccessibilityManager) context.getSystemService(Context.ACCESSIBILITY_SERVICE);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_YES);
        setFocusable(true);
        setFocusableInTouchMode(false);
        setContentDescription("Orbital flight field. Use the aiming controls below to play.");
        setId(R.id.flight_field);
    }

    @Override protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        cancelGesture();
        scale = Math.min(w / 360f, h / 520f);
        originX = (w - 360 * scale) / 2f;
        originY = (h - 520 * scale) / 2f;
    }

    public boolean calmer() { return model.settings.reduceMotion || !ValueAnimator.areAnimatorsEnabled(); }
    public void setRoseTrailEnabled(boolean enabled) {
        if (roseTrailEnabled != enabled) { roseTrailEnabled = enabled; invalidate(); }
    }
    private boolean strong() {
        return model.settings.highContrast || (Build.VERSION.SDK_INT >= 36 && accessibility != null
                && accessibility.isHighContrastTextEnabled());
    }

    @Override protected void onDraw(Canvas canvas) {
        super.onDraw(canvas);
        if (scale <= 0 || !Float.isFinite(scale)) return;
        int saved = canvas.save();
        canvas.translate(originX, originY); canvas.scale(scale, scale);
        rect.set(0, 0, 360, 520);
        shape.reset(); shape.addRoundRect(rect, 26, 26, Path.Direction.CW); canvas.clipPath(shape);
        fill(PANEL);
        paint.setShader(background);
        canvas.drawRect(rect, paint); paint.setShader(null);
        stroke(alpha(MINT, strong() ? 0.65 : 0.22), strong() ? 1.5f : 1f, null);
        rect.set(0.75f, 0.75f, 359.25f, 519.25f); canvas.drawRoundRect(rect, 25, 25, paint);
        for (int i = 0; i < 94; i++) {
            fill(alpha(CREAM, i % 5 == 0 ? 0.45 : 0.17));
            canvas.drawCircle((i * 127 + 29) % 338 + 11, (i * 211 + 37) % 498 + 11,
                    i % 11 == 0 ? 1.2f : 0.6f, paint);
        }
        boolean calm = calmer(), high = strong();
        double time = model.engine == null ? 0 : model.engine.state.elapsed;
        for (int i = 0; i < model.stage().wells.size(); i++) {
            GravityWell well = model.stage().wells.get(i);
            Vec center = well.position(time);
            int ink = i % 2 == 0 ? CORAL : MINT;
            if (!calm) glow(canvas, center, 85, alpha(ink, 0.18));
            for (int ring = 1; ring <= 4; ring++) {
                stroke(alpha(ink, high ? 0.72 : 0.23), high ? 1.1f : 0.8f, ring % 2 == 0 ? ringDash : null);
                canvas.drawCircle((float) center.x, (float) center.y, (float) well.radius + ring * 16, paint);
            }
            fill(ink);
            paint.setShader(new LinearGradient((float) center.x - 20, (float) center.y - 20,
                    (float) center.x + 20, (float) center.y + 20,
                    new int[]{alpha(ink, 0.92), Color.rgb(26, 39, 47), INK}, null, Shader.TileMode.CLAMP));
            canvas.drawCircle((float) center.x, (float) center.y, (float) well.radius, paint);
            paint.setShader(null);
            stroke(ink, high ? 2f : 1.3f, null);
            canvas.drawCircle((float) center.x, (float) center.y, (float) well.radius, paint);
            rect.set((float) (center.x - well.radius * 1.65), (float) (center.y - well.radius * .4),
                    (float) (center.x + well.radius * 1.65), (float) (center.y + well.radius * .4));
            stroke(alpha(CREAM, high ? 0.85 : 0.6), 1, null); canvas.drawOval(rect, paint);
        }
        if (model.canAim() && model.prediction != null) {
            stroke(alpha(MINT, high ? 1 : .72), high ? 2 : 1.5f, routeDash);
            drawLine(canvas, model.prediction.points);
            if (aiming) {
                Vec pull = model.stage().start.minus(model.velocity().times(1 / 2.2));
                stroke(CORAL, 1.5f, pullDash);
                canvas.drawLine((float) model.stage().start.x, (float) model.stage().start.y,
                        (float) pull.x, (float) pull.y, paint);
                stroke(CORAL, 1.5f, null); canvas.drawCircle((float) pull.x, (float) pull.y, 8, paint);
            }
        }
        if (!calm && model.trail.size() > 1) {
            stroke(alpha(roseTrailEnabled ? ROSE : MINT, high ? .65 : .4), 2, null); drawLine(canvas, model.trail);
        }
        for (int i = 0; i < model.stage().sparks.size(); i++) {
            Vec spark = model.stage().sparks.get(i);
            boolean collected = model.engine != null && model.engine.state.collected.contains(i);
            if (!collected) {
                if (!calm) glow(canvas, spark, 18, alpha(CREAM, .2));
                fill(CREAM); shape.reset();
                shape.moveTo((float) spark.x, (float) spark.y - 7.5f);
                shape.lineTo((float) spark.x + 5, (float) spark.y);
                shape.lineTo((float) spark.x, (float) spark.y + 7.5f);
                shape.lineTo((float) spark.x - 5, (float) spark.y); shape.close(); canvas.drawPath(shape, paint);
            } else {
                stroke(alpha(MINT, high ? .8 : .5), 1.2f, null);
                canvas.drawCircle((float) spark.x, (float) spark.y, 4, paint);
            }
        }
        Vec dock = model.stage().dock, start = model.stage().start;
        stroke(alpha(MINT, high ? .75 : .35), 1, null);
        canvas.drawCircle((float) dock.x, (float) dock.y, (float) model.stage().dockRadius + 7, paint);
        stroke(MINT, 2.5f, dockDash);
        canvas.drawCircle((float) dock.x, (float) dock.y, (float) model.stage().dockRadius, paint);
        label(canvas, "DOCK", dock.x, Math.max(20, dock.y - model.stage().dockRadius - 14), 10, MINT, Typeface.MONOSPACE);
        stroke(alpha(CREAM, high ? .75 : .4), 1.2f, ringDash);
        canvas.drawCircle((float) start.x, (float) start.y, 22, paint);
        label(canvas, "DEPART", start.x, Math.min(508, start.y + 39), 10, MUTED, Typeface.MONOSPACE);
        Vec position = model.engine == null ? start : model.engine.state.position;
        Vec velocity = model.engine == null ? model.velocity() : model.engine.state.velocity;
        int shipSaved = canvas.save();
        canvas.translate((float) position.x, (float) position.y);
        canvas.rotate((float) Math.toDegrees(Math.atan2(velocity.y, velocity.x)));
        if (model.phase == GameModel.Phase.FLYING && !calm) {
            fill(alpha(roseTrailEnabled ? ROSE : MINT, .8)); shape.reset(); shape.moveTo(-7, -2); shape.lineTo(-17, 0); shape.lineTo(-7, 2); shape.close();
            canvas.drawPath(shape, paint);
        }
        fill(CREAM); shape.reset(); shape.moveTo(11, 0); shape.quadTo(0, -7, -8, -6);
        shape.lineTo(-5, 0); shape.lineTo(-8, 6); shape.quadTo(0, 7, 11, 0); shape.close();
        canvas.drawPath(shape, paint); fill(INK); canvas.drawCircle(3, 0, 2, paint);
        canvas.restoreToCount(shipSaved);
        label(canvas, String.format(Locale.ROOT, "%02d", model.stageIndex + 1), 303, 485, 70, alpha(CREAM, .065), Typeface.SERIF);
        canvas.restoreToCount(saved);
    }

    private void fill(int color) {
        paint.setStyle(Paint.Style.FILL); paint.setColor(color); paint.setShader(null); paint.setPathEffect(null);
    }
    private void stroke(int color, float width, DashPathEffect dash) {
        paint.setStyle(Paint.Style.STROKE); paint.setColor(color); paint.setShader(null); paint.setStrokeWidth(width);
        paint.setStrokeCap(Paint.Cap.ROUND); paint.setStrokeJoin(Paint.Join.ROUND); paint.setPathEffect(dash);
    }
    private void glow(Canvas canvas, Vec center, float radius, int color) {
        fill(color); paint.setShader(new RadialGradient((float) center.x, (float) center.y, radius,
                new int[]{color, Color.TRANSPARENT}, null, Shader.TileMode.CLAMP));
        canvas.drawCircle((float) center.x, (float) center.y, radius, paint); paint.setShader(null);
    }
    private void drawLine(Canvas canvas, List<Vec> points) {
        if (points.isEmpty()) return;
        shape.reset(); shape.moveTo((float) points.get(0).x, (float) points.get(0).y);
        for (int i = 1; i < points.size(); i++) shape.lineTo((float) points.get(i).x, (float) points.get(i).y);
        canvas.drawPath(shape, paint);
    }
    private void label(Canvas canvas, String text, double x, double y, float size, int color, Typeface typeface) {
        fill(color); paint.setTypeface(typeface); paint.setTextSize(size); paint.setTextAlign(Paint.Align.CENTER);
        canvas.drawText(text, (float) x, (float) y, paint);
    }
    public static int alpha(int color, double opacity) {
        return (color & 0x00ffffff) | ((int) Math.round(255 * Math.max(0, Math.min(1, opacity))) << 24);
    }

    public void syncAccessibility() {
        int sparks = model.engine == null ? 0 : model.engine.state.collected.size();
        String description = "Orbital flight field. " + model.stage().wells.size() + " gravity wells. "
                + sparks + " of " + model.stage().sparks.size() + " sparks collected. ";
        if (model.canAim()) description += "Use Angle, Power, Route guide and Launch below to play without dragging.";
        else if (model.phase == GameModel.Phase.FLYING) description += "Use Pause below to save this flight.";
        else if (model.phase == GameModel.Phase.PAUSED) description += "Choose Continue flight or Return to launch below.";
        else if (model.phase == GameModel.Phase.WON) description += "Docked. Choose Next stage or replay below.";
        else description += "Flight ended. Choose Try again below.";
        if (!description.equals(lastDescription)) { lastDescription = description; setContentDescription(description); }
    }

    @Override public void onInitializeAccessibilityNodeInfo(AccessibilityNodeInfo info) {
        super.onInitializeAccessibilityNodeInfo(info);
        info.setClassName("android.view.View");
        info.setClickable(false);
        // The native controls expose every gameplay action. The board is a labeled read-only overview for TalkBack.
    }

    @Override public boolean onTouchEvent(MotionEvent event) {
        if (accessibility != null && accessibility.isTouchExplorationEnabled()) { cancelGesture(); return false; }
        // Pointer IDs may be reused. A late event from A must never move, finish or cancel B.
        if (event.getActionMasked() != MotionEvent.ACTION_DOWN
                && (!aiming || event.getDownTime() != gestureDownTime)) return aiming;
        switch (event.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                if (event.getDownTime() <= latestAcceptedDownTime) return aiming;
                if (!model.canAim() || event.getPointerCount() != 1 || scale <= 0) return false;
                cancelGesture();
                Vec start = world(event.getX(), event.getY());
                GameModel.AimToken started = model.beginAim(start);
                if (started == null) return false;
                gestureToken = started; gestureDownTime = event.getDownTime();
                latestAcceptedDownTime = gestureDownTime;
                aiming = true; pointer = event.getPointerId(0);
                getParent().requestDisallowInterceptTouchEvent(true);
                return true;
            case MotionEvent.ACTION_MOVE:
                int index = event.findPointerIndex(pointer);
                if (index < 0 || event.getPointerCount() != 1 || !model.canAim()) { cancelGesture(gestureToken); return true; }
                // Coalesce high-frequency touch samples to one trajectory preview per display frame.
                // The release path below always evaluates its exact final position immediately.
                pendingAim = world(event.getX(index), event.getY(index));
                pendingAimToken = gestureToken; pendingAimDownTime = gestureDownTime;
                if (pendingAimFrame == null) {
                    pendingAimFrame = new AimFrame(gestureToken, gestureDownTime); postOnAnimation(pendingAimFrame);
                }
                return true;
            case MotionEvent.ACTION_UP:
                GameModel.AimToken released = gestureToken;
                discardPending(released);
                int finalIndex = event.findPointerIndex(pointer);
                if (finalIndex >= 0) model.endAim(released, world(event.getX(finalIndex), event.getY(finalIndex)));
                else model.cancelAim(released);
                boolean launched = model.phase == GameModel.Phase.FLYING;
                cancelGesture(released);
                performClick(); listener.onAimChanged(true, launched); invalidate(); return true;
            case MotionEvent.ACTION_POINTER_DOWN:
            case MotionEvent.ACTION_POINTER_UP:
            case MotionEvent.ACTION_CANCEL:
                cancelGesture(gestureToken); listener.onAimChanged(false, false); return true;
            default: return aiming;
        }
    }
    @Override public boolean performClick() { super.performClick(); return true; }
    private Vec world(float x, float y) { return new Vec((x - originX) / scale, (y - originY) / scale); }
    private void discardPending(GameModel.AimToken token) {
        if (pendingAimFrame != null && pendingAimFrame.token == token) {
            removeCallbacks(pendingAimFrame); pendingAimFrame = null;
        }
        if (pendingAimToken == token) {
            pendingAim = null; pendingAimToken = null; pendingAimDownTime = Long.MIN_VALUE;
        }
    }
    public void cancelGesture() { cancelGesture(gestureToken); }
    private void cancelGesture(GameModel.AimToken token) {
        if (token == null || token != gestureToken) return;
        discardPending(token); model.cancelAim(token);
        aiming = false; gestureToken = null; gestureDownTime = Long.MIN_VALUE; pointer = MotionEvent.INVALID_POINTER_ID;
        if (getParent() != null) getParent().requestDisallowInterceptTouchEvent(false);
        invalidate();
    }
    @Override protected void onDetachedFromWindow() { cancelGesture(); super.onDetachedFromWindow(); }
}
