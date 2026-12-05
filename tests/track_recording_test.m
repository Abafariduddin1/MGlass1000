#import "../MGTrackRecording.h"
#include <assert.h>
#include <math.h>

static CMSampleBufferRef packet(int index, BOOL audible) {
    AudioStreamBasicDescription desc = {0};
    desc.mSampleRate = 8000;
    desc.mFormatID = kAudioFormatLinearPCM;
    desc.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
    BOOL bigEndian = index % 2 == 0;
    if (bigEndian) desc.mFormatFlags |= kAudioFormatFlagIsBigEndian;
    desc.mBytesPerPacket = desc.mBytesPerFrame = 2;
    desc.mFramesPerPacket = desc.mChannelsPerFrame = 1;
    desc.mBitsPerChannel = 16;
    CMAudioFormatDescriptionRef format = NULL;
    assert(CMAudioFormatDescriptionCreate(NULL, &desc, 0, NULL, 0, NULL, NULL, &format) == noErr);
    CMBlockBufferRef data = NULL;
    int16_t pcm[800];
    for (int i = 0; i < 800; ++i) {
        int16_t value = audible ? (int16_t)(sin(i * 0.2) * 9000) : 0;
        pcm[i] = bigEndian ? (int16_t)CFSwapInt16HostToBig((uint16_t)value) : value;
    }
    assert(CMBlockBufferCreateWithMemoryBlock(NULL, NULL, sizeof(pcm), NULL, NULL, 0, sizeof(pcm), 0, &data) == noErr);
    assert(CMBlockBufferReplaceDataBytes(pcm, data, 0, sizeof(pcm)) == noErr);
    CMSampleBufferRef sample = NULL;
    CMSampleTimingInfo timing = { CMTimeMake(1, 8000), CMTimeMake(index, 10), kCMTimeInvalid };
    size_t size = 2;
    assert(CMSampleBufferCreateReady(NULL, data, format, 800, 1, &timing, 1, &size, &sample) == noErr);
    CFRelease(format); CFRelease(data);
    return sample;
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc == 2);
        MGTrackRecording *track = [MGTrackRecording new];
        track.url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        track.expectedPTS = NAN; track.duration = 3;
        for (int i = 0; i < 20; i++) {
            CMSampleBufferRef sample = packet(i, i >= 10);
            [track append:sample]; CFRelease(sample);
            if (track.failure || fabs(track.seconds - (i + 1) / 10.0) >= 0.001 ||
                fabs(track.audible - (i >= 10 ? (i - 9) / 10.0 : 0)) >= 0.001) {
                NSLog(@"Packet %d failure=%@ recorded=%.6f audible=%.6f", i, track.failure, track.seconds, track.audible);
                return 1;
            }
        }
        assert(!track.failure && fabs(track.seconds - 2) < 0.001 && fabs(track.audible - 1) < 0.001);
        CMSampleBufferRef jumped = packet(24, YES);
        [track append:jumped]; CFRelease(jumped);
        assert(track.failure && fabs(track.seconds - 2) < 0.001);
        track.file = nil;
        AVAudioFile *file = [[AVAudioFile alloc] initForReading:track.url error:NULL];
        assert(file && file.length == 16000);
        AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:file.processingFormat frameCapacity:16000];
        assert([file readIntoBuffer:pcm error:NULL] && pcm.frameLength == 16000);
        for (int i = 8000; i < 16000; i++) {
            double expected = (int16_t)(sin((i % 800) * 0.2) * 9000) / 32768.0;
            assert(fabs(pcm.floatChannelData[0][i] - expected) < 0.001);
        }
        puts("Native PCM recording, silence detection, interrupted timestamps and CAF reopening passed.");
    }
    return 0;
}
