#include "../RTLCGesture.h"
#include <assert.h>

int main(void) {
    assert(!RTLCTrackDrag(false, 0, 0));
    assert(!RTLCTrackDrag(false, 3.99, 0));
    assert(RTLCTrackDrag(false, -4, 0));
    assert(RTLCTrackDrag(false, 0, 4));
    assert(RTLCTrackDrag(false, 3, 3));
    assert(RTLCTrackDrag(true, 0, 0));

    assert(RTLCDragScale(0, 0) == 0);
    assert(RTLCDragScale(-4, 0) == 0);
    assert(RTLCDragScale(4.001, 0) < 0.001);
    assert(RTLCDragScale(0, 8) == 0.5);
    assert(fabs(RTLCDragScale(3, 4) - 0.2) < 0.000001);

    assert(!RTLCShouldMove(true, false));
    assert(!RTLCShouldMove(false, true));
    assert(RTLCShouldMove(true, true));

    // A tap, an uninterrupted hold, and the timer-delivery fallback.
    assert(RTLCClassifyRelease(true, false, true, false, false) == RTLCReleaseActivate);
    assert(RTLCClassifyRelease(true, false, true, true, true) == RTLCReleaseHold);
    assert(RTLCClassifyRelease(true, false, true, false, true) == RTLCReleaseHold);
    // Sliding before unlock must not move, dock, or accidentally activate.
    assert(RTLCClassifyRelease(true, true, true, false, false) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(true, true, true, false, true) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(true, true, false, true, true) == RTLCReleaseDock);
    assert(RTLCClassifyRelease(true, false, false, false, false) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(false, false, true, false, false) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(false, true, true, true, true) == RTLCReleaseCancel);
    return 0;
}
