#import "MGSongPlayer.h"
#import "MGAudioDSP.h"
#import "MGSongStore.h"
#import "MGStreamEffects.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>
#import "MGSongEffects.h"
#include <math.h>
#include <stdlib.h>

NSArray<NSString *> *MGEQNames(void) {
    static NSArray<NSString *> *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        int count = MGEQPresetCount();
        NSMutableArray<NSString *> *list = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
        for (int i = 0; i < count; i++) {
            [list addObject:[NSString stringWithUTF8String:MGEQPresetName(i)]];
        }
        names = [list copy];
    });
    return names;
}

NSString *const MGSongPlaybackChanged = @"com.custom.mangaglass.playbackChanged";

@implementation MGSongPlayer {
    AVAudioEngine *_engine;
    AVAudioFile *_file;
    AVAudioPlayerNode *_node;
    AVAudioUnitVarispeed *_speed;
    AVAudioUnitEQ *_eq;
    AVAudioUnitEffect *_limiter;
    NSUInteger _generation;
    NSArray<NSDictionary *> *_queue;
    NSUInteger _position;
    AVAudioFramePosition _startFrame;
    AVAudioFramePosition _totalFrames;
    double _sampleRate;
    NSTimeInterval _pausedTime;
}
+ (instancetype)shared {
    static MGSongPlayer *player;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ player = [self new]; });
    return player;
}
- (instancetype)init {
    if ((self = [super init])) {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        [center addObserver:self selector:@selector(sessionChanged:) name:AVAudioSessionInterruptionNotification object:nil];
        [center addObserver:self selector:@selector(sessionChanged:) name:AVAudioSessionRouteChangeNotification object:nil];
        [center addObserver:self selector:@selector(sessionChanged:) name:AVAudioSessionMediaServicesWereResetNotification object:nil];
    }
    return self;
}
- (void)sessionChanged:(NSNotification *)notice {
    if ([notice.name isEqual:AVAudioSessionRouteChangeNotification] &&
        [notice.userInfo[AVAudioSessionRouteChangeReasonKey] unsignedIntegerValue] != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
    if ([notice.name isEqual:AVAudioSessionInterruptionNotification] &&
        [notice.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] != AVAudioSessionInterruptionTypeBegan) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [self stop]; });
}
- (void)configurationChanged:(NSNotification *)notice {
    dispatch_async(dispatch_get_main_queue(), ^{ if (notice.object == self->_engine) [self stop]; });
}
- (BOOL)playing { return _engine.isRunning && _node.isPlaying; }
- (NSTimeInterval)duration {
    return (_sampleRate > 0 && _totalFrames > 0) ? (NSTimeInterval)_totalFrames / _sampleRate : 0;
}
- (NSTimeInterval)currentTime {
    NSTimeInterval total = self.duration;
    if (total <= 0) return 0;
    if (self.playing) {
        AVAudioTime *nodeTime = _node.lastRenderTime;
        AVAudioTime *playerTime = nodeTime ? [_node playerTimeForNodeTime:nodeTime] : nil;
        if (playerTime && playerTime.sampleRate > 0) {
            double frames = (double)_startFrame + (double)playerTime.sampleTime;
            NSTimeInterval t = frames / _sampleRate;
            if (t < 0) t = 0;
            if (t > total) t = total;
            return t;
        }
    }
    NSTimeInterval t = _pausedTime;
    if (t < 0) t = 0;
    if (t > total) t = total;
    return t;
}
- (void)notify { [NSNotificationCenter.defaultCenter postNotificationName:MGSongPlaybackChanged object:self]; }
- (void)stop { _queue=nil; [self resetEngine]; }
- (void)resetEngine {
    if (!_engine) return;
    ++_generation;
    [NSNotificationCenter.defaultCenter removeObserver:self name:AVAudioEngineConfigurationChangeNotification object:_engine];
    [_node stop];
    [_engine stop];
    _engine = nil; _node = nil; _file = nil; _speed = nil; _eq = nil; _limiter = nil; _songID = nil; _currentSong=nil;
    _startFrame = 0; _totalFrames = 0; _sampleRate = 0; _pausedTime = 0;
    [self notify];
}
- (void)apply:(NSDictionary *)song {
    if (![_songID isEqual:song[@"id"]]) return;
    MGSongEffects effects = MGNormalizeEffects([song[@"rate"] floatValue], [song[@"bass"] floatValue]);
    int preset = (int)[song[@"eq"] integerValue];
    if (preset < 0 || preset >= MGEQPresetCount()) preset = 0;
    MGDSPSettings settings = MGDSPNormalize((MGDSPSettings){effects.rate, effects.bass, preset});
    _currentSong=[song copy];
    if (_queue.count && [_queue[_position][@"id"] isEqual:song[@"id"]]) {
        NSMutableArray *updated=[_queue mutableCopy]; updated[_position]=_currentSong; _queue=[updated copy];
    }
    _speed.rate = settings.rate;
    _speed.bypass = fabsf(settings.rate - 1.0f) < 0.001f;
    double sampleRate = _file.processingFormat.sampleRate;
    if (!(sampleRate > 1000.0)) sampleRate = 44100.0;
    for (int i = 0; i < MG_EQ_BANDS; i++) {
        AVAudioUnitEQFilterParameters *band = _eq.bands[(NSUInteger)i];
        float gain = MGEQPresetGain(settings.eq, i);
        band.gain = gain;
        band.bypass = fabsf(gain) < 0.01f || MGEQBandFrequency(i) >= (float)(0.45 * sampleRate);
    }
    float bFreq[3], bGain[3], bBW[3];
    MGDSPBassFilters(settings.bass, bFreq, bGain, bBW);
    for (int i = 0; i < 3; i++) {
        AVAudioUnitEQFilterParameters *band = _eq.bands[(NSUInteger)(MG_EQ_BANDS + i)];
        band.frequency = bFreq[i];
        band.gain = bGain[i];
        band.bandwidth = bBW[i];
        band.bypass = fabsf(bGain[i]) < 0.01f;
    }
    _eq.globalGain = MGDSPPreampDB(settings, sampleRate);
    _eq.bypass = (settings.eq == 0 && settings.bass < 0.05f);
    _limiter.bypass = _eq.bypass;
}
- (void)scheduleFromFrame:(AVAudioFramePosition)startFrame generation:(NSUInteger)generation {
    if (!_file || !_node || startFrame >= _totalFrames) return;
    AVAudioFrameCount remaining = (AVAudioFrameCount)(_totalFrames - startFrame);
    __weak typeof(self) weakSelf = self;
    [_node scheduleSegment:_file startingFrame:startFrame frameCount:remaining atTime:nil
        completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
        (void)type;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) owner = weakSelf;
            if (owner && owner->_generation == generation && ![owner advance:1 error:NULL]) [owner stop];
        });
    }];
}
- (void)seekToTime:(NSTimeInterval)seconds {
    if (!_engine || !_node || !_file || _sampleRate <= 0 || _totalFrames <= 0) return;
    NSTimeInterval total = self.duration;
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    if (seconds > total - 0.15) seconds = MAX(0, total - 0.15);
    AVAudioFramePosition target = (AVAudioFramePosition)llround(seconds * _sampleRate);
    if (target < 0) target = 0;
    if (target >= _totalFrames) target = _totalFrames - 1;
    BOOL wasPlaying = self.playing;
    NSUInteger generation = ++_generation;
    [_node stop];
    _startFrame = target;
    _pausedTime = (NSTimeInterval)target / _sampleRate;
    [self scheduleFromFrame:target generation:generation];
    if (wasPlaying) {
        if (!_engine.isRunning) [_engine startAndReturnError:NULL];
        [_node play];
    }
    [self notify];
}
- (BOOL)toggle:(NSDictionary *)song error:(NSError **)error {
    if ([_songID isEqual:song[@"id"]]) {
        if (self.playing) {
            _pausedTime = self.currentTime;
            [_node pause]; [_engine pause];
        } else {
            if (![_engine startAndReturnError:error]) { [self stop]; return NO; }
            [_node play];
        }
        [self notify]; return YES;
    }
    _queue=nil;
    return [self startSong:song seekTo:0 error:error];
}
- (BOOL)playSongs:(NSArray<NSDictionary *> *)songs shuffled:(BOOL)shuffle error:(NSError **)error {
    return [self playSongs:songs startingAt:0 shuffled:shuffle seekTo:0 error:error];
}
- (BOOL)playSongs:(NSArray<NSDictionary *> *)songs startingAt:(NSUInteger)index shuffled:(BOOL)shuffle seekTo:(NSTimeInterval)seconds error:(NSError **)error {
    if (!songs.count) return NO;
    NSMutableArray *order=[songs mutableCopy];
    NSUInteger startIndex = index < order.count ? index : 0;
    if (shuffle) {
        for (NSUInteger i=order.count;i>1;--i)
            [order exchangeObjectAtIndex:i-1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
        startIndex = 0;
    }
    _queue=[order copy]; _position=startIndex;
    return [self startSong:_queue[_position] seekTo:seconds error:error];
}
- (BOOL)advance:(NSInteger)step error:(NSError **)error {
    if (!_queue.count) return NO;
    NSInteger position=(NSInteger)_position+step;
    if (position<0) position=0;
    if ((NSUInteger)position>=_queue.count) {
        if (!self.repeat) return NO;
        position=0;
    }
    _position=(NSUInteger)position;
    return [self startSong:_queue[_position] seekTo:0 error:error];
}
- (BOOL)startSong:(NSDictionary *)song seekTo:(NSTimeInterval)seconds error:(NSError **)error {
    [self resetEngine];
    NSURL *url = [MGSongStore.shared audioURL:song];
    if (!url) return NO;
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:error];
    if (!file) return NO;
    AVAudioEngine *engine = [AVAudioEngine new];
    MGStreamMarkPrivateEngine(engine);
    AVAudioFormat *output = [engine.outputNode outputFormatForBus:0];
    if (output.sampleRate <= 0 || !output.channelCount) {
        if (error) *error = [NSError errorWithDomain:@"MangaGlass.Audio" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Connect an audio output and try again."}];
        return NO;
    }
    _engine = engine; _file = file; _node = [AVAudioPlayerNode new];
    _totalFrames = file.length;
    _sampleRate = file.processingFormat.sampleRate;
    _speed = [AVAudioUnitVarispeed new]; _eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:MG_DSP_FILTERS];
    AudioComponentDescription limDesc = {kAudioUnitType_Effect, kAudioUnitSubType_PeakLimiter, kAudioUnitManufacturer_Apple, 0, 0};
    _limiter = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:limDesc];
    AudioUnitSetParameter(_limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.002f, 0);
    AudioUnitSetParameter(_limiter.audioUnit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.060f, 0);
    AudioUnitSetParameter(_limiter.audioUnit, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, 0.0f, 0);
    [_engine attachNode:_node]; [_engine attachNode:_speed]; [_engine attachNode:_eq]; [_engine attachNode:_limiter];
    AVAudioFormat *format = _file.processingFormat;
    [_engine connect:_node to:_speed format:format];
    [_engine connect:_speed to:_eq format:format];
    [_engine connect:_eq to:_limiter format:format];
    [_engine connect:_limiter to:_engine.mainMixerNode format:format];
    for (int i = 0; i < MG_EQ_BANDS; i++) {
        AVAudioUnitEQFilterParameters *frequencyBand = _eq.bands[(NSUInteger)i];
        frequencyBand.filterType = AVAudioUnitEQFilterTypeParametric;
        frequencyBand.frequency = MGEQBandFrequency(i);
        frequencyBand.bandwidth = 1.0f;
    }
    _eq.bands[MG_EQ_BANDS].filterType = AVAudioUnitEQFilterTypeLowShelf;
    _eq.bands[MG_EQ_BANDS + 1].filterType = AVAudioUnitEQFilterTypeParametric;
    _eq.bands[MG_EQ_BANDS + 2].filterType = AVAudioUnitEQFilterTypeParametric;
    _songID = [song[@"id"] copy];
    [self apply:song];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(configurationChanged:) name:AVAudioEngineConfigurationChangeNotification object:_engine];
    if (![_engine startAndReturnError:error]) { [self stop]; return NO; }
    NSTimeInterval total = self.duration;
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    if (total > 0.5 && seconds > total - 0.5) seconds = 0;
    _startFrame = (_sampleRate > 0) ? (AVAudioFramePosition)llround(seconds * _sampleRate) : 0;
    if (_startFrame >= _totalFrames) _startFrame = 0;
    _pausedTime = (_sampleRate > 0) ? (NSTimeInterval)_startFrame / _sampleRate : 0;
    NSUInteger generation = ++_generation;
    [self scheduleFromFrame:_startFrame generation:generation];
    [_node play]; [self notify];
    return YES;
}
@end
