#include "../MGCaptureRules.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

int main(void) {
    assert(MGCaptureCanStart(0.2, 180));
    assert(MGCaptureCanStart(0.95, 180));
    assert(!MGCaptureCanStart(1.2, 180));
    assert(!MGCaptureCanStart(80, 180));
    assert(!MGCaptureCanStart(NAN, 180));
    assert(!MGCaptureCanStart(0, INFINITY));
    assert(MGCaptureComplete(179.8, 180, 160));
    assert(MGCaptureComplete(179.05, 180, 160));
    assert(!MGCaptureComplete(178.5, 180, 160));
    assert(!MGCaptureComplete(179.8, 180, 0));
    assert(!MGCaptureComplete(30, 180, 30));
    assert(!MGCaptureComplete(190, 180, 180));
    assert(!MGCaptureComplete(1.6, 2, 1.6));
    assert(MGCaptureContinuous(NAN, 50));
    assert(MGCaptureContinuous(50.02, 50.021));
    assert(!MGCaptureContinuous(1, 1.25));
    assert(!MGCaptureContinuous(1, NAN));
    assert(MGCaptureSeek(80, 0, 1));
    assert(MGCaptureSeek(40, 100, 1));
    assert(!MGCaptureSeek(40, 45, 5));
    puts("Capture start, continuity, seeking, silence and completion checks passed.");
}
