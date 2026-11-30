#include "MGCaptureRules.h"
#include <math.h>

bool MGCaptureCanStart(double elapsed, double duration) {
    return isfinite(elapsed) && elapsed >= 0 && elapsed <= 0.35 &&
           isfinite(duration) && duration >= 2 && duration <= 3600;
}
bool MGCaptureComplete(double seconds, double duration, double audibleSeconds) {
    return MGCaptureCanStart(0, duration) && isfinite(seconds) &&
           fabs(seconds - duration) <= fmin(0.5, duration * 0.015) && audibleSeconds >= 0.25;
}
bool MGCaptureContinuous(double expectedPTS, double pts) {
    return isfinite(pts) && (isnan(expectedPTS) || fabs(pts - expectedPTS) <= 0.05);
}
bool MGCaptureSeek(double previous, double current, double sincePreviousChange) {
    return current < previous - 0.35 || current > previous + sincePreviousChange + 0.65;
}
