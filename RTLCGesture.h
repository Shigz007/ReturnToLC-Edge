#ifndef RTLC_GESTURE_H
#define RTLC_GESTURE_H
#include <math.h>
#include <stdbool.h>

static const double RTLCHoldDuration = 0.35;
static const double RTLCHoldTolerance = 10.0;
static const double RTLCDragDistance = 3.0;
static const double RTLCSettingsDuration = 0.80;
static const double RTLCSettingsTolerance = 5.0;
static const double RTLCDoubleTapInterval = 0.35;
// deadline == 0 means no first tap is pending.
static inline bool RTLCSecondTapBeginsWithInterval(double deadline, double time, double interval) {
    return deadline > 0 && time <= deadline && time >= deadline - interval;
}
static inline bool RTLCSecondTapBegins(double deadline, double time) {
    return RTLCSecondTapBeginsWithInterval(deadline, time, RTLCDoubleTapInterval);
}
typedef enum { RTLCReleaseCancel, RTLCReleaseActivate, RTLCReleaseDock, RTLCReleaseHold, RTLCReleaseSettings } RTLCReleaseAction;
typedef struct {
    double x, y, time, anchorX, anchorY, start, settingsDuration, holdDuration;
    double vx, vy, originX, originY;
    bool cancelled, unlocked, dragged, settingsMoved, settingsArmed;
} RTLCGesture;

static inline RTLCGesture RTLCBegin(double x, double y, double t) {
    RTLCGesture g = {0};
    g.x = g.anchorX = g.originX = x;
    g.y = g.anchorY = g.originY = y;
    g.time = g.start = t;
    g.settingsDuration = RTLCSettingsDuration;
    g.holdDuration = RTLCHoldDuration;
    return g;
}

static inline bool RTLCUnlock(RTLCGesture *g, double t) {
    if (g->cancelled || g->unlocked || t < g->start + g->holdDuration) return false;
    g->unlocked = true;
    g->anchorX = g->x;
    g->anchorY = g->y;
    g->time = t;
    return true;
}

// A touch timestamp can cross the deadline before the main queue runs its timer.
static inline void RTLCSample(RTLCGesture *g, double x, double y, double t) {
    if (g->cancelled) return;
    double sx = x - g->originX, sy = y - g->originY;
    if (sx*sx + sy*sy > RTLCSettingsTolerance*RTLCSettingsTolerance) g->settingsMoved = true;
    double deadline = g->start + g->holdDuration;
    if (t >= deadline) RTLCUnlock(g, deadline);
    double distance = hypot(x - g->anchorX, y - g->anchorY);
    if (!g->unlocked) {
        if (distance > RTLCHoldTolerance) g->cancelled = true;
    } else {
        double dt = t - g->time;
        if (dt >= 0.10) {
            g->vx = g->vy = 0;
        } else if (dt > 0.0001) {
            double weight = 1 - exp(-dt / 0.032);
            g->vx += weight * ((x - g->x) / dt - g->vx);
            g->vy += weight * ((y - g->y) / dt - g->vy);
        }
        g->dragged = g->dragged || distance > RTLCDragDistance;
    }
    g->x = x;
    g->y = y;
    g->time = fmax(g->time, t);
}

static inline bool RTLCArmSettings(RTLCGesture *g, double t, bool inside) {
    if (g->cancelled || !g->unlocked || g->dragged || g->settingsMoved ||
        g->settingsArmed || !inside || t < g->start + g->settingsDuration) return false;
    g->settingsArmed = true;
    return true;
}

static inline RTLCReleaseAction RTLCRelease(const RTLCGesture *g, bool ended, bool inside) {
    if (!ended || g->cancelled) return RTLCReleaseCancel;
    if (g->dragged) return RTLCReleaseDock;
    if (g->unlocked) {
        if (g->settingsArmed && inside && !g->settingsMoved && g->time >= g->start + g->settingsDuration)
            return RTLCReleaseSettings;
        return RTLCReleaseHold;
    }
    return inside ? RTLCReleaseActivate : RTLCReleaseCancel;
}

static inline double RTLCDragScale(double dx, double dy) {
    double d = hypot(dx, dy);
    return d > RTLCDragDistance ? 1 - RTLCDragDistance / d : 0;
}

static inline double RTLCClamp(double x, double lo, double hi) {
    return fmax(lo, fmin(hi, x));
}

// Smooth resistance beyond a boundary. The maximum overshoot is finite.
static inline double RTLCRubber(double value, double lo, double hi, double limit) {
    double edge = RTLCClamp(value, lo, hi);
    double delta = value - edge;
    return limit > 0 ? edge + delta / (1 + fabs(delta) / limit) : edge;
}

static inline double RTLCProjected(double p, double v, double span, bool horizontal) {
    double speed = fabs(v);
    double speedFloor = horizontal ? 220 : 70;
    double cap = horizontal ? span * 0.65 : fmin(90, span * 0.16);
    double extra = fmax(0, speed - speedFloor) * (horizontal ? 0.18 : 0.09);
    return p + copysign(fmin(cap, extra), v);
}

static inline double RTLCSpringSpeed(double dx, double dy, double vx, double vy) {
    double d2 = dx * dx + dy * dy;
    return d2 < 16 ? 0 : RTLCClamp((dx * vx + dy * vy) / d2, 0, 5);
}

typedef struct { double x, y; } RTLCStretch;
static inline RTLCStretch RTLCDragStretch(double vx, double vy) {
    double v = hypot(vx, vy);
    double h = v > 0 ? (vx * vx) / (v * v) : 0;
    double amount = fmin(1, v / 1300);
    RTLCStretch s = {1.18 + amount * (0.31 * h - 0.24),
                     1.03 + amount * (0.09 - 0.18 * h)};
    return s;
}
// Both endpoints refer to the allowed center of the button, not the window.
static inline double RTLCDockFraction(double y, double top, double bottom) {
    return bottom > top ? RTLCClamp((y - top) / (bottom - top), 0, 1) : 0.5;
}
static inline double RTLCDockY(double fraction, double top, double bottom) {
    if (fraction <= 0) return top;
    if (fraction >= 1) return bottom;
    return top + fraction * (bottom - top);
}
typedef struct { double top, left, bottom, right; } RTLCInsets;

// Large camera-side insets are a layout heuristic, not a hardware identifier.
// Limit the outward shift to the former idle position.
static inline double RTLCIslandShift(double inset, int cameraSide, bool left) {
    return cameraSide == (left ? -1 : 1) && inset >= 59 ? 6 : 0;
}

// A large inset on the physical camera side is a layout signal, not a model check.
static inline int RTLCBlockedDockSide(int cameraSide, double left, double right) {
    if (cameraSide == -1 && RTLCIslandShift(left, cameraSide, true) > 0) return -1;
    if (cameraSide ==  1 && RTLCIslandShift(right, cameraSide, false) > 0) return 1;
    return 0;
}
static inline bool RTLCVisibleDockLeading(bool savedLeading, int blockedSide) {
    return blockedSide ? blockedSide > 0 : savedLeading;
}

// cameraSide: -1 physical top is on the left, +1 right, 0 unknown.
// Use the screen's own safe area as a conservative corner allowance.
static inline RTLCInsets RTLCLandscapeInsets(RTLCInsets safe, double height,
                                            double targetHeight, int cameraSide) {
    double side = fmax(safe.left, safe.right);
    double available = fmax(0, (height - targetHeight) / 2);
    double corner = fmin(available, side);
    safe.top = fmax(safe.top, fmax(corner, fmin(available, 0.08 * height)));
    safe.bottom = fmax(safe.bottom, fmax(corner, fmin(available, 0.11 * height)));
    // Keep asymmetric host margins and both insets if orientation is unknown.
    if (side > 0 && fabs(safe.left - safe.right) < 1) {
        if (cameraSide < 0) safe.right = 0;
        if (cameraSide > 0) safe.left = 0;
    }
    return safe;
}
#endif
