#pragma once
#include <stdbool.h>
bool MGCaptureCanStart(double elapsed, double duration);
bool MGCaptureComplete(double seconds, double duration, double audibleSeconds);
bool MGCaptureContinuous(double expectedPTS, double pts);
bool MGCaptureSeek(double previous, double current, double sincePreviousChange);
