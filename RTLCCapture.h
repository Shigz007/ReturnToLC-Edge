#ifndef RTLC_CAPTURE_H
#define RTLC_CAPTURE_H
#include <math.h>
#include <stdbool.h>

static inline bool RTLCCaptureFits(double cx, double cy, double cw, double ch,
                                  double x, double y, double w, double h) {
    if (!isfinite(cx) || !isfinite(cy) || !isfinite(cw) || !isfinite(ch) ||
        !isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) ||
        cw <= 0 || ch <= 0 || w <= 0 || h <= 0) return false;
    // Permit small UIKit rounding, never a canvas covering only part of the key.
    const double epsilon = 0.5;
    return x >= cx - epsilon && y >= cy - epsilon &&
        x + w <= cx + cw + epsilon && y + h <= cy + ch + epsilon;
}

#endif
