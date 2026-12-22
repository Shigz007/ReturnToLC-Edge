#include "../RTLCGesture.h"
#include "../RTLCCapture.h"
#include "../RTLCAppearancePreview.h"
#include <assert.h>
#include <stdio.h>

static void closeTo(double a, double b) { assert(fabs(a - b) < 1e-8); }

static void tapAndHold(void) {
    RTLCGesture g = RTLCBegin(12, 10, 0);
    RTLCSample(&g, 18, 18, 0.34); // 10 pt on the diagonal
    assert(!RTLCUnlock(&g, 0.349));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseActivate);
    assert(RTLCRelease(&g, true, false) == RTLCReleaseCancel);
    assert(RTLCRelease(&g, false, true) == RTLCReleaseCancel);
    assert(RTLCUnlock(&g, 0.35));
    assert(!RTLCUnlock(&g, 0.36));
    closeTo(g.anchorX, 18);
    closeTo(g.anchorY, 18);
    RTLCSample(&g, 21.0, 18, 0.40);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);
    RTLCSample(&g, 21.01, 18, 0.42);
    assert(RTLCRelease(&g, true, false) == RTLCReleaseDock);
    RTLCSample(&g, 18, 18, 0.44);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseDock);
    assert(RTLCRelease(&g, false, true) == RTLCReleaseCancel);

    g = RTLCBegin(0, 0, 0);
    RTLCSample(&g, -10.001, 0, 0.25);
    RTLCSample(&g, 0, 0, 0.36);
    assert(!RTLCUnlock(&g, 0.40));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseCancel);
    g = RTLCBegin(0, 0, 100);
    RTLCSample(&g, 0, 0, 100.35);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);
    RTLCSample(&g, 20, 0, 100.36);
    assert(RTLCRelease(&g, true, false) == RTLCReleaseDock);
    assert(g.vx > 0);
    RTLCSample(&g, 20, 0, 100.56);
    closeTo(g.vx, 0);
}
static void settingsEntry(void) {
    RTLCGesture g = RTLCBegin(20, 20, 100);
    g.settingsDuration = 0.80;
    RTLCSample(&g, 20, 20, 100.349);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseActivate);
    RTLCSample(&g, 20, 20, 100.35);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);
    RTLCSample(&g, 20, 20, 100.799);
    assert(!RTLCArmSettings(&g, 100.799, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);
    assert(!RTLCArmSettings(&g, 100.8, false));
    RTLCSample(&g, 20, 20, 100.8);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);
    assert(RTLCArmSettings(&g, 100.8, true));
    assert(!RTLCArmSettings(&g, 100.9, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseSettings);
    assert(RTLCRelease(&g, false, true) == RTLCReleaseCancel);
    assert(RTLCRelease(&g, true, false) == RTLCReleaseHold);
    RTLCSample(&g, 24, 20, 100.85);
    RTLCSample(&g, 20, 20, 100.90);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseDock);

    g = RTLCBegin(20, 20, 0);
    g.settingsDuration = 0.80;
    RTLCSample(&g, 26, 20, 0.20);
    RTLCSample(&g, 20, 20, 0.30);
    RTLCSample(&g, 20, 20, 0.80);
    assert(!RTLCArmSettings(&g, 0.80, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);

    g = RTLCBegin(20, 20, 0);
    g.settingsDuration = 0.80;
    RTLCSample(&g, 21, 20, 0.80);
    assert(RTLCArmSettings(&g, 0.80, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseSettings);

    g = RTLCBegin(20, 20, 0);
    g.settingsDuration = 0.80;
    RTLCSample(&g, 20, 20, 0.35);
    RTLCSample(&g, 24, 20, 0.41);
    assert(!RTLCArmSettings(&g, 0.80, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseDock);
    g = RTLCBegin(0, 0, 0);
    g.holdDuration = 0.45;
    RTLCSample(&g, 0, 0, 0.449);
    assert(!g.unlocked);
    RTLCSample(&g, 0, 0, 0.45);
    assert(g.unlocked);
    assert(fabs(RTLCSettingsDuration - 0.80) < 1e-9);
    RTLCSample(&g, 2.9, 0, 0.799);
    assert(!g.dragged);
    assert(!RTLCArmSettings(&g, 0.799, true));
    RTLCSample(&g, 2.9, 0, 0.80);
    assert(RTLCArmSettings(&g, 0.80, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseSettings);

    g = RTLCBegin(0, 0, 0);
    g.holdDuration = 0.25;
    RTLCSample(&g, 0, 0, 0.25);
    assert(g.unlocked);
    RTLCSample(&g, 3.1, 0, 0.35);
    RTLCSample(&g, 0, 0, 1.0);
    assert(!RTLCArmSettings(&g, 1.0, true));
    assert(RTLCRelease(&g, true, true) == RTLCReleaseDock);
}
static void motion(void) {
    closeTo(RTLCDragScale(0, 0), 0);
    closeTo(RTLCDragScale(1.5, 0), 0);
    closeTo(RTLCDragScale(3, -4), 0.4);
    closeTo(RTLCProjected(180, 200, 400, true), 180);
    assert(RTLCProjected(30, 1500, 400, true) > 200);
    assert(RTLCProjected(370, -1500, 400, true) < 200);
    closeTo(RTLCProjected(300, -5000, 800, false), 210);
    closeTo(RTLCSpringSpeed(0, 0, 100, 200), 0);
    closeTo(RTLCSpringSpeed(10, 0, -100, 0), 0);
    closeTo(RTLCSpringSpeed(10, 0, 100, 0), 5);
    closeTo(RTLCSpringSpeed(100, 0, 200, 0), 2);
    closeTo(RTLCRubber(500, 0, 400, 0), 400);
    closeTo(RTLCRubber(0, 0, 400, 5), 0);
    closeTo(RTLCRubber(200, 0, 400, 5), 200);
    for (int i = 0; i <= 10000; ++i) {
        double p = RTLCRubber(-i, 0, 400, 5);
        assert(p > -5 && p <= 0);
        closeTo(400 - p, RTLCRubber(400 + i, 0, 400, 5));
        assert(RTLCRubber(-i-1, 0, 400, 5) < p);
        RTLCStretch h = RTLCDragStretch(i, 0);
        RTLCStretch v = RTLCDragStretch(0, -i);
        assert(h.x <= 1.250001 && h.y >= 0.939999);
        assert(v.x >= 0.939999 && v.y <= 1.120001);
        closeTo(RTLCProjected(0, i, 400, true), -RTLCProjected(0, -i, 400, true));
    }
}
static void landscape(void) {
    RTLCInsets phone = {0, 62, 21, 62};
    RTLCInsets a = RTLCLandscapeInsets(phone, 402, 76, -1);
    RTLCInsets b = RTLCLandscapeInsets(phone, 402, 76, 1);
    closeTo(a.left, 62);
    closeTo(a.right, 0);
    closeTo(a.left, b.right);
    closeTo(a.right, b.left);
    closeTo(a.top + 38, 100);
    closeTo(402 - a.bottom - 38, 302);
    closeTo(874 - a.right - 7.5, 866.5);
    closeTo(a.left - RTLCIslandShift(a.left, -1, true) + 7.5, 63.5);
    closeTo(874 - b.right + RTLCIslandShift(b.right, 1, false) - 7.5, 810.5);
    closeTo(RTLCIslandShift(62, -1, false), 0);
    closeTo(RTLCIslandShift(62, 1, true), 0);
    closeTo(RTLCIslandShift(62, 0, true), 0);
    closeTo(RTLCIslandShift(47, -1, true), 0);
    closeTo(RTLCIslandShift(59, 1, false), 6);
    // Both saved sides restore when the camera-side policy is inactive.
    for (int saved = 0; saved <= 1; ++saved) {
        assert(!RTLCVisibleDockLeading(saved, RTLCBlockedDockSide(-1, 62, 62)));
        assert(RTLCVisibleDockLeading(saved, RTLCBlockedDockSide(1, 62, 62)));
        assert(RTLCVisibleDockLeading(saved, RTLCBlockedDockSide(0, 62, 62)) == saved);
        assert(RTLCVisibleDockLeading(saved, RTLCBlockedDockSide(-1, 47, 62)) == saved);
        assert(RTLCVisibleDockLeading(saved, RTLCBlockedDockSide(1, 62, 47)) == saved);
    }
    RTLCInsets unknown = RTLCLandscapeInsets(phone, 402, 76, 0);
    closeTo(unknown.left, 62);
    closeTo(unknown.right, 62);
    RTLCInsets flat = {0, 0, 0, 0};
    RTLCInsets band = RTLCLandscapeInsets(flat, 375, 76, 1);
    closeTo(band.top, 30);
    closeTo(band.bottom, 41.25);
    for (int h = 320; h <= 480; ++h) {
        RTLCInsets m = RTLCLandscapeInsets(phone, h, 76, 1);
        assert(m.top >= 0.08*h && m.bottom >= 0.11*h);
        assert(m.top + m.bottom + 76 < h);
        for (int f = 0; f <= 100; ++f) {
            double lo = m.top + 38, hi = h - m.bottom - 38;
            double pt = 874 * 0.08 + 38, pb = 874 * 0.89 - 38;
            double y = pt + (pb - pt) * (f / 100.0);
            double saved = RTLCDockFraction(y, pt, pb);
            double rotated = RTLCDockY(saved, lo, hi);
            closeTo(rotated, lo + (hi - lo) * (f / 100.0));
            closeTo(RTLCDockY(RTLCDockFraction(rotated, lo, hi), pt, pb), y);
            closeTo(RTLCDockY(RTLCDockFraction(pb + 40, pt, pb), lo, hi), hi);
            closeTo(RTLCDockY(RTLCDockFraction(pt - 40, pt, pb), lo, hi), lo);
        }
    }
}
static void captureGeometry(void) {
    assert(RTLCCaptureFits(0, 0, 9, 58, 0, 0, 9, 58));
    assert(RTLCCaptureFits(0, 0, 9, 58, -0.25, 0, 9, 58));
    assert(!RTLCCaptureFits(0, 0, 9, 40, 0, 0, 9, 58));
    assert(!RTLCCaptureFits(0, 0, 9, 58, -2, 0, 9, 58));
    assert(!RTLCCaptureFits(0, 0, 9, 0, 0, 0, 9, 58));
    assert(!RTLCCaptureFits(0, 0, 9, 58, NAN, 0, 9, 58));
}
int main(void) {
    RTLCSliderTickFeedback ticks = {88, 0};
    assert(RTLCSliderTickCrossed(&ticks, 89.7) == 0);
    assert(RTLCSliderTickCrossed(&ticks, 90.1) == 90);
    assert(RTLCSliderTickCrossed(&ticks, 89.8) == 0);
    assert(RTLCSliderTickCrossed(&ticks, 90.2) == 0);
    assert(RTLCSliderTickCrossed(&ticks, 94) == 0);
    assert(RTLCSliderTickCrossed(&ticks, 89) == 90);
    assert(RTLCSliderTickCrossed(&ticks, 72) == 80);
    assert(fabs(RTLCDoubleTapInterval - 0.35) < 1e-9);
    const double tapDeadline = 12 + RTLCDoubleTapInterval;
    assert(!RTLCSecondTapBegins(0, 12.1));
    assert(!RTLCSecondTapBegins(tapDeadline, 11.99));
    assert(RTLCSecondTapBegins(tapDeadline, 12.01));
    assert(RTLCSecondTapBegins(tapDeadline, 12.35));
    assert(!RTLCSecondTapBegins(tapDeadline, 12.36));
    assert(RTLCSecondTapBeginsWithInterval(12.50, 12.49, 0.50));
    assert(!RTLCSecondTapBeginsWithInterval(12.20, 12.21, 0.20));
    RTLCGesture custom = RTLCBegin(5, 5, 1.0);
    custom.settingsDuration = 1.25;
    assert(RTLCUnlock(&custom, 1.35));
    assert(!RTLCArmSettings(&custom, 2.24, true));
    assert(RTLCArmSettings(&custom, 2.25, true));
    RTLCSample(&custom, 5, 5, 2.25);
    assert(RTLCRelease(&custom, true, true) == RTLCReleaseSettings);
    captureGeometry();
    assert(RTLCStep(-5, 5, 2) == 0 && RTLCStep(9, 5, 2) == 4);
    assert(RTLCStep(1.49, 5, 2) == 1 && RTLCStep(1.50, 5, 2) == 2);
    assert(RTLCSizePercent(0) == 80 && RTLCSizePercent(4) == 120 && RTLCSizePercent(NAN) == 100);
    assert(RTLCOpacityPercent(-1) == 70 && RTLCOpacityPercent(9) == 100 && RTLCOpacityPercent(NAN) == 100);
    closeTo(RTLCSizeWidth(2), 9);
    closeTo(RTLCSizeHeight(2), 58);
    closeTo(RTLCSizeHitHeight(0), 76);
    closeTo(RTLCSizeHitHeight(4), 81.6);
    assert(RTLCFinePercent(88.8, 70, 100) == 89);
    assert(RTLCFinePercent(83, 70, 100) == 83);
    assert(RTLCFinePercent(96, 70, 84) == 84);
    assert(RTLCFinePercent(0, 70, 100) == 70);
    closeTo(RTLCFineHitWidth(60), 32);
    closeTo(RTLCFineHitWidth(80), 33);
    closeTo(RTLCFineHitWidth(100), 34);
    closeTo(RTLCFineHitWidth(120), 35);
    closeTo(RTLCFineHitWidth(140), 36);
    closeTo(RTLCFineHitWidth(101), 34.05);
    closeTo(RTLCFineHitHeight(80), 76);
    closeTo(RTLCFineHitHeight(120), 81.6);
    int savedIdle = 90;
    assert(RTLCEffectiveIdle(80, savedIdle) == 80);
    assert(RTLCEffectiveIdle(100, savedIdle) == 90);
    assert(RTLCEffectiveIdle(92, 83) == 83);
    assert(RTLCIdleFraction(30) == 0 && RTLCIdleFraction(100) == 1);
    assert(RTLCFinePercent(55, RTLCFineSizeMin, RTLCFineSizeMax) == 60);
    assert(RTLCFinePercent(179, RTLCFineSizeMin, RTLCFineSizeMax) == 140);
    assert(RTLCFinePercent(9, RTLCFineOpacityMin, RTLCFineOpacityMax) == 30);
    assert(RTLCFinePercent(80, RTLCFineOpacityMin, 30) == 30);
    assert(RTLCEffectiveIdle(30, 100) == 30 && RTLCEffectiveIdle(100, 45) == 45);
    assert(RTLCFineHitHeight(60) == 76 && fabs(RTLCFineHitHeight(RTLCFineSizeMax) - 93.2) < 1e-6);
    for (int p = 30; p <= 100; p++) {
        assert(RTLCFinePercent(RTLCIdlePercentFromFraction(RTLCIdleFraction(p)), 30, 100) == p);
    }
    assert(fabs(RTLCIdleFraction(80) - 50.0 / 70) < 1e-6);
    assert(RTLCIdleFraction(80.1) > RTLCIdleFraction(80));
    assert(fabs(RTLCIdleFraction(80.25) - 50.25 / 70) < 1e-6);
    landscape();
    tapAndHold();
    settingsEntry();
    motion();
    puts("Gesture, release, velocity, spring, stretch and edge tests passed.");
    return 0;
}
