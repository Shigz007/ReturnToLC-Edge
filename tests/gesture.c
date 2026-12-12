#include "../RTLCGesture.h"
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
    RTLCSample(&g, 19.5, 18, 0.40);
    assert(RTLCRelease(&g, true, true) == RTLCReleaseHold);
    RTLCSample(&g, 19.51, 18, 0.42);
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
static void motion(void) {
    closeTo(RTLCDragScale(0, 0), 0);
    closeTo(RTLCDragScale(1.5, 0), 0);
    closeTo(RTLCDragScale(3, -4), 0.7);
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
int main(void) {
    tapAndHold();
    motion();
    puts("Gesture, release, velocity, spring, stretch and edge tests passed.");
    return 0;
}
