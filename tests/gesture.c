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

    assert(RTLCClassifyRelease(true, false, true, false) == RTLCReleaseActivate);
    assert(RTLCClassifyRelease(true, false, true, true) == RTLCReleaseHold);
    assert(RTLCClassifyRelease(true, false, false, false) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(true, false, false, true) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(true, true, true, false) == RTLCReleaseDock);
    assert(RTLCClassifyRelease(true, true, false, true) == RTLCReleaseDock);
    assert(RTLCClassifyRelease(false, false, true, false) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(false, false, true, true) == RTLCReleaseCancel);
    assert(RTLCClassifyRelease(false, true, true, true) == RTLCReleaseCancel);
    return 0;
}
