#ifndef RTLC_GESTURE_H
#define RTLC_GESTURE_H

#include <math.h>
#include <stdbool.h>

static const double RTLCDragDistance = 4.0;
static const double RTLCHoldDuration = 0.45;

static inline bool RTLCTrackDrag(bool alreadyDragged, double dx, double dy) {
    return alreadyDragged || dx * dx + dy * dy >= RTLCDragDistance * RTLCDragDistance;
}

// Subtract the slop from the displacement continuously, so crossing the
// threshold starts movement from zero instead of jumping four points.
static inline double RTLCDragScale(double dx, double dy) {
    double distance = hypot(dx, dy);
    return distance > RTLCDragDistance ? 1.0 - RTLCDragDistance / distance : 0.0;
}

typedef enum {
    RTLCReleaseCancel,
    RTLCReleaseActivate,
    RTLCReleaseDock,
    RTLCReleaseHold
} RTLCReleaseAction;

static inline bool RTLCShouldMove(bool moved, bool dragUnlocked) {
    return moved && dragUnlocked;
}

static inline RTLCReleaseAction RTLCClassifyRelease(bool endedNormally, bool moved, bool inside,
                                                       bool dragUnlocked, bool elapsedHold) {
    if (!endedNormally) return RTLCReleaseCancel;
    if (moved) return RTLCShouldMove(moved, dragUnlocked) ? RTLCReleaseDock : RTLCReleaseCancel;
    if (!inside) return RTLCReleaseCancel;
    return (dragUnlocked || elapsedHold) ? RTLCReleaseHold : RTLCReleaseActivate;
}
#endif
