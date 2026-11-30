#import "MGTrackRecording.h"
#import "MGCaptureRules.h"
#include <math.h>
#include <stdlib.h>

static BOOL MGHasSignal(AVAudioPCMBuffer *pcm) {
    const AudioBufferList *list = pcm.audioBufferList;
    for (UInt32 i = 0; i < list->mNumberBuffers; i++) {
        AudioBuffer b = list->mBuffers[i];
        NSUInteger n = (NSUInteger)pcm.frameLength * b.mNumberChannels;
        for (NSUInteger j = 0; j < n; j++) {
            switch (pcm.format.commonFormat) {
                case AVAudioPCMFormatFloat32: if (fabsf(((float *)b.mData)[j]) > 0.0001f) return YES; break;
                case AVAudioPCMFormatFloat64: if (fabs(((double *)b.mData)[j]) > 0.0001) return YES; break;
                case AVAudioPCMFormatInt16: if (abs(((int16_t *)b.mData)[j]) > 3) return YES; break;
                case AVAudioPCMFormatInt32: if (llabs(((int32_t *)b.mData)[j]) > 214748) return YES; break;
                default: return NO;
            }
        }
    }
    return NO;
}

@implementation MGTrackRecording
- (void)append:(CMSampleBufferRef)sample {
    if (_failure || _seconds >= _duration) return;
    CMItemCount frames = CMSampleBufferGetNumSamples(sample);
    CMFormatDescriptionRef desc = CMSampleBufferGetFormatDescription(sample);
    const AudioStreamBasicDescription *asbd = desc ? CMAudioFormatDescriptionGetStreamBasicDescription(desc) : NULL;
    double pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
    if (!asbd || asbd->mFormatID != kAudioFormatLinearPCM || asbd->mChannelsPerFrame < 1 ||
        asbd->mChannelsPerFrame > 2 || !isfinite(asbd->mSampleRate) || asbd->mSampleRate <= 0 ||
        frames <= 0 || frames > 262144 || !MGCaptureContinuous(_expectedPTS, pts)) {
        _failure = @"Audio format changed or samples were interrupted."; return;
    }
    AVAudioFormat *format = [[AVAudioFormat alloc] initWithStreamDescription:asbd];
    if (!format || format.commonFormat == AVAudioOtherFormat || (_format && ![_format isEqual:format])) {
        _failure = @"The delivered PCM format is unsupported or changed."; return;
    }
    NSError *error = nil;
    if (!_file) {
        NSNumber *freeBytes = nil;
        [_url.URLByDeletingLastPathComponent getResourceValue:&freeBytes forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
        double expectedBytes = _duration * asbd->mSampleRate * asbd->mChannelsPerFrame * ((asbd->mBitsPerChannel + 7) / 8);
        if (freeBytes && freeBytes.doubleValue < expectedBytes + 64000000) {
            _failure = @"Insufficient space for this track."; return;
        }
        _format = format;
        _file = [[AVAudioFile alloc] initForWriting:_url settings:format.settings commonFormat:format.commonFormat
                                        interleaved:format.isInterleaved error:&error];
        if (!_file) { _failure = error.localizedDescription ?: @"Could not create the recording."; return; }
    }
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:(AVAudioFrameCount)frames];
    pcm.frameLength = (AVAudioFrameCount)frames;
    if (!pcm || CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, 0, (int32_t)frames, pcm.mutableAudioBufferList) != noErr) {
        _failure = @"iOS returned unreadable audio."; return;
    }
    if (![_file writeFromBuffer:pcm error:&error]) { _failure = error.localizedDescription ?: @"Writing audio failed."; return; }
    double length = frames / asbd->mSampleRate;
    _expectedPTS = pts + length;
    _seconds += length;
    if (MGHasSignal(pcm)) _audible += length;
    if (_seconds > _duration + 0.5) _failure = @"Audio ran past the reported track boundary.";
}
@end

