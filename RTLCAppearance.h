#include <math.h>
#include <stdbool.h>

typedef struct { double min, max, initial; } RTLCRange;
static const RTLCRange ranges[] = {{.65, 1.65, 1}, {.1, 1, 1}, {0, 1, .32}, {.5, 30, 3}};
static inline double RTLCValue(int i, double value) {
    RTLCRange r = ranges[i];
    return isfinite(value) ? fmax(r.min, fmin(value, r.max)) : r.initial;
}
static inline bool RTLCCanFade(bool down, bool tracking, bool panel, bool suspended) {
    return !down && !tracking && !panel && !suspended;
}
typedef enum { RTLCNone, RTLCWait, RTLCSettings } RTLCAction;
static inline RTLCAction RTLCTap(bool pending, bool activate) {
    return !activate ? RTLCNone : pending ? RTLCSettings : RTLCWait;
}
