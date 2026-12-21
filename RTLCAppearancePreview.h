#ifndef RTLC_APPEARANCE_PREVIEW_H
#define RTLC_APPEARANCE_PREVIEW_H
#include <math.h>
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
#endif
