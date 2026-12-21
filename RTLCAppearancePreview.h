#ifndef RTLC_APPEARANCE_PREVIEW_H
#define RTLC_APPEARANCE_PREVIEW_H
#include <math.h>
#include <stdbool.h>
enum { RTLCFineSizeMin = 60, RTLCFineSizeMax = 150, RTLCFineOpacityMin = 30, RTLCFineOpacityMax = 100 };
enum { RTLCSizeCount = 5, RTLCSizeDefault = 2, RTLCOpacityCount = 4, RTLCOpacityDefault = 3 };
static inline int RTLCStep(double v, int count, int fallback) {
    if (!isfinite(v)) return fallback;
    return (int)lround(fmax(0, fmin(count - 1, v)));
}
static inline int RTLCSizePercent(double i) { return 80 + 10 * RTLCStep(i, RTLCSizeCount, RTLCSizeDefault); }
static inline int RTLCOpacityPercent(double i) { return 70 + 10 * RTLCStep(i, RTLCOpacityCount, RTLCOpacityDefault); }
static inline double RTLCSizeWidth(double i) { return 9 * RTLCSizePercent(i) / 100.0; }
static inline double RTLCSizeHeight(double i) { return 58 * RTLCSizePercent(i) / 100.0; }
static inline double RTLCSizeHitHeight(double i) { return fmax(76, RTLCSizeHeight(i) + 12); }
static inline int RTLCFinePercent(double raw, int lo, int hi, bool snap) {
    double v = isfinite(raw) ? fmax(lo, fmin(hi, raw)) : fmax(lo, fmin(hi, 100));
    if (snap) {
        double tick = 10 * round(v / 10);
        if (tick >= lo && tick <= hi && fabs(v - tick) <= 1.5) v = tick;
    }
    return (int)lround(v);
}
static inline double RTLCFineSizeWidth(int percent) { return 9 * percent / 100.0; }
static inline double RTLCFineSizeHeight(int percent) { return 58 * percent / 100.0; }
static inline double RTLCFineHitHeight(int percent) { return fmax(76, RTLCFineSizeHeight(percent) + 12); }
static inline int RTLCEffectiveIdle(int active, int saved) { return active < saved ? active : saved; }
static inline float RTLCIdleFraction(double percent) {
    return (float)(fmin(RTLCFineOpacityMax, fmax(RTLCFineOpacityMin, percent)) - RTLCFineOpacityMin)
        / (RTLCFineOpacityMax - RTLCFineOpacityMin);
}
static inline double RTLCIdlePercentFromFraction(double fraction) {
    return RTLCFineOpacityMin + (RTLCFineOpacityMax - RTLCFineOpacityMin) * fraction;
}
#endif
