#include "MGCaptureRules.h"
#include <math.h>

bool MGCaptureCanStart(double elapsed, double duration) {
    return isfinite(elapsed) && elapsed >= 0 && elapsed <= 1.0 &&
           isfinite(duration) && duration >= 2 && duration <= 3600;
}
bool MGCaptureComplete(double seconds, double duration, double audibleSeconds) {
    return MGCaptureCanStart(0, duration) && isfinite(seconds) &&
           fabs(seconds - duration) <= fmin(1.0, duration * 0.15) && audibleSeconds >= 0.25;
}
bool MGCaptureContinuous(double expectedPTS, double pts) {
    return isfinite(pts) && (isnan(expectedPTS) || fabs(pts - expectedPTS) <= 0.12);
}
bool MGCaptureSeek(double previous, double current, double sincePreviousChange) {
    return current < previous - 0.50 || current > previous + sincePreviousChange + 0.85;
}
