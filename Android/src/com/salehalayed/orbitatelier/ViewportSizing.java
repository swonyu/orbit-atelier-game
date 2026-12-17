package com.salehalayed.orbitatelier;

/** Pixel sizing from the measured, inset-aware parent; never from the physical display. */
public final class ViewportSizing {
    private ViewportSizing() {}

    public static int contentExtent(int measured, int leadingPadding, int trailingPadding) {
        long available = (long) Math.max(0, measured) - Math.max(0, leadingPadding) - Math.max(0, trailingPadding);
        return (int) Math.max(0, available);
    }

    public static int columnWidth(int measuredParent, int parentStart, int parentEnd, int maximumWidth) {
        return Math.min(contentExtent(measuredParent, parentStart, parentEnd), Math.max(0, maximumWidth));
    }

    public static int boardHeight(int innerWidth, int safeViewportHeight, float density) {
        if (innerWidth <= 0 || safeViewportHeight <= 0 || !Float.isFinite(density) || density <= 0) return 0;
        double aspectHeight = innerWidth * (520.0 / 360.0);
        double preferred = Math.min(aspectHeight, Math.min(520 * density, safeViewportHeight * .53));
        // Keep the board useful in short landscape windows, without exceeding its aspect-fit height.
        return (int) Math.max(1, Math.round(Math.max(Math.min(260 * density, aspectHeight), preferred)));
    }

    public static int dialogWidth(int safeViewportWidth, int margin, int maximum) {
        if (safeViewportWidth <= 0) return 0;
        return Math.max(1, Math.min(Math.max(1, maximum), Math.max(1, safeViewportWidth - Math.max(0, margin))));
    }

    public static int dialogHeight(int safeViewportHeight, int margin, int preferredMinimum) {
        if (safeViewportHeight <= 0) return 0;
        return Math.min(safeViewportHeight, Math.max(Math.max(1, preferredMinimum),
                safeViewportHeight - Math.max(0, margin)));
    }
}
