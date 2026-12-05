#import "MGTrackRecording.h"
#import "MGCaptureRules.h"
#import <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <string.h>
#include <stdlib.h>

static NSString *MGDescribePCM(const AudioStreamBasicDescription *d) {
    return [NSString stringWithFormat:@"%.0f Hz, %u ch, %u bit, %u bytes/frame, flags 0x%X",
            d->mSampleRate, (unsigned)d->mChannelsPerFrame, (unsigned)d->mBitsPerChannel,
            (unsigned)d->mBytesPerFrame, (unsigned)d->mFormatFlags];
}

static BOOL MGHasSignal(AVAudioPCMBuffer *pcm) {
    for (AVAudioChannelCount ch = 0; ch < pcm.format.channelCount; ++ch) {
        const float *samples = pcm.floatChannelData[ch];
        for (AVAudioFrameCount i = 0; i < pcm.frameLength; ++i)
            if (fabsf(samples[i]) > 0.0001f) return YES;
    }
    return NO;
}

@implementation MGTrackRecording {
    AudioConverterRef _converter;
    AudioStreamBasicDescription _input;
}
- (void)dealloc {
    if (_converter) AudioConverterDispose(_converter);
}
- (void)append:(CMSampleBufferRef)sample {
    if (_failure || _seconds >= _duration) return;
    CMItemCount frames = CMSampleBufferGetNumSamples(sample);
    CMFormatDescriptionRef desc = CMSampleBufferGetFormatDescription(sample);
    const AudioStreamBasicDescription *asbd = desc ? CMAudioFormatDescriptionGetStreamBasicDescription(desc) : NULL;
    double pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
    if (!asbd || asbd->mFormatID != kAudioFormatLinearPCM || asbd->mChannelsPerFrame < 1 ||
        asbd->mChannelsPerFrame > 2 || !isfinite(asbd->mSampleRate) || asbd->mSampleRate <= 0 ||
        frames <= 0 || frames > 262144) {
        _failure = asbd ? [@"Unreadable input: " stringByAppendingString:MGDescribePCM(asbd)] : @"Missing audio format.";
        return;
    }
    if (!MGCaptureContinuous(_expectedPTS, pts)) { _failure = @"Audio timestamps were interrupted."; return; }
    if (_format && (_format.sampleRate != asbd->mSampleRate || _format.channelCount != asbd->mChannelsPerFrame)) {
        _failure = [@"Audio route changed: " stringByAppendingString:MGDescribePCM(asbd)]; return;
    }
    if (!_format) _format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:asbd->mSampleRate channels:asbd->mChannelsPerFrame];
    if (!_format) { _failure = [@"Invalid output format for " stringByAppendingString:MGDescribePCM(asbd)]; return; }

    // ReplayKit can deliver non-native byte order and packed integer samples.
    // Give Core Audio the original stream description and convert into native planar floats.
    if (!_converter || memcmp(&_input, asbd, sizeof(_input)) != 0) {
        if (_converter) { AudioConverterDispose(_converter); _converter = NULL; }
        OSStatus status = AudioConverterNew(asbd, _format.streamDescription, &_converter);
        if (status != noErr) {
            _failure = [NSString stringWithFormat:@"PCM converter error %d (%@).", (int)status, MGDescribePCM(asbd)]; return;
        }
        _input = *asbd;
    }
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_format frameCapacity:(AVAudioFrameCount)frames];
    if (!pcm) { _failure = @"Could not allocate the audio buffer."; return; }
    pcm.frameLength = (AVAudioFrameCount)frames;

    const uint32_t flags = kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment;
    size_t listSize = 0;
    OSStatus status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, &listSize, NULL, 0,
        NULL, NULL, flags, NULL);
    if (status != noErr || listSize < sizeof(AudioBufferList)) {
        _failure = [NSString stringWithFormat:@"PCM buffer sizing error %d (%@).", (int)status, MGDescribePCM(asbd)]; return;
    }
    AudioBufferList *input = malloc(listSize);
    if (!input) { _failure = @"Could not allocate the input audio buffer list."; return; }
    CMBlockBufferRef retained = NULL;
    status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, &listSize, input,
        listSize, kCFAllocatorDefault, kCFAllocatorDefault, flags, &retained);
    if (status == noErr)
        status = AudioConverterConvertComplexBuffer(_converter, (UInt32)frames, input, pcm.mutableAudioBufferList);
    else
        _failure = [NSString stringWithFormat:@"PCM buffer extraction error %d (%@).", (int)status, MGDescribePCM(asbd)];
    if (retained) CFRelease(retained);
    free(input);
    if (status != noErr) {
        if (!_failure) _failure = [NSString stringWithFormat:@"PCM conversion error %d (%@).", (int)status, MGDescribePCM(asbd)];
        return;
    }
    NSError *error = nil;
    if (!_file) {
        BOOL storeInt16 = !(asbd->mFormatFlags & kAudioFormatFlagIsFloat) && asbd->mBitsPerChannel <= 16;
        NSNumber *freeBytes = nil;
        [_url.URLByDeletingLastPathComponent getResourceValue:&freeBytes forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
        double expectedBytes = _duration * asbd->mSampleRate * asbd->mChannelsPerFrame * (storeInt16 ? 2 : 4);
        if (freeBytes && freeBytes.doubleValue < expectedBytes + 64000000) {
            _failure = @"Insufficient space for this track."; return;
        }
        AVAudioFormat *disk = [[AVAudioFormat alloc] initWithCommonFormat:storeInt16 ? AVAudioPCMFormatInt16 : AVAudioPCMFormatFloat32
            sampleRate:_format.sampleRate channels:_format.channelCount interleaved:YES];
        _file = [[AVAudioFile alloc] initForWriting:_url settings:disk.settings commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:&error];
        if (!_file) { _failure = error.localizedDescription ?: @"Could not create the recording."; return; }
    }
    if (![_file writeFromBuffer:pcm error:&error]) { _failure = error.localizedDescription ?: @"Writing audio failed."; return; }
    double length = frames / asbd->mSampleRate;
    _expectedPTS = pts + length;
    _seconds += length;
    if (MGHasSignal(pcm)) _audible += length;
    if (_seconds > _duration + 1.0) _failure = @"Audio ran past the reported track boundary.";
}
- (void)appendPlanarFloat:(float *const *)channels channelCount:(int)channelCount sampleRate:(double)sampleRate frames:(size_t)frames {
    if (_failure || _seconds >= _duration || !channels || frames == 0) return;
    if (channelCount < 1 || channelCount > 2 || !isfinite(sampleRate) || sampleRate <= 0 || frames > 262144) {
        _failure = @"Unsupported tap audio format.";
        return;
    }
    if (_format && (_format.sampleRate != sampleRate || (int)_format.channelCount != channelCount)) {
        _failure = @"Audio route changed during capture.";
        return;
    }
    if (!_format) {
        _format = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:sampleRate channels:(AVAudioChannelCount)channelCount];
        if (!_format) { _failure = @"Invalid capture output format."; return; }
    }
    AVAudioPCMBuffer *pcm = [[AVAudioPCMBuffer alloc] initWithPCMFormat:_format frameCapacity:(AVAudioFrameCount)frames];
    if (!pcm) { _failure = @"Could not allocate capture audio buffer."; return; }
    pcm.frameLength = (AVAudioFrameCount)frames;
    for (int ch = 0; ch < channelCount; ch++) {
        if (channels[ch]) memcpy(pcm.floatChannelData[ch], channels[ch], frames * sizeof(float));
        else memset(pcm.floatChannelData[ch], 0, frames * sizeof(float));
    }
    NSError *error = nil;
    if (!_file) {
        NSNumber *freeBytes = nil;
        [_url.URLByDeletingLastPathComponent getResourceValue:&freeBytes forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
        double expectedBytes = _duration * sampleRate * (double)channelCount * 2.0;
        if (freeBytes && freeBytes.doubleValue < expectedBytes + 64000000) {
            _failure = @"Insufficient space for this track."; return;
        }
        AVAudioFormat *disk = [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatInt16
            sampleRate:_format.sampleRate channels:_format.channelCount interleaved:YES];
        _file = [[AVAudioFile alloc] initForWriting:_url settings:disk.settings commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:&error];
        if (!_file) { _failure = error.localizedDescription ?: @"Could not create the recording."; return; }
    }
    if (![_file writeFromBuffer:pcm error:&error]) { _failure = error.localizedDescription ?: @"Writing audio failed."; return; }
    double length = (double)frames / sampleRate;
    _seconds += length;
    if (MGHasSignal(pcm)) _audible += length;
    if (_seconds > _duration + 1.0) _failure = @"Audio ran past the reported track boundary.";
}
@end
