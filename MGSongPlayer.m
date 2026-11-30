#import "MGSongPlayer.h"
#import "MGSongStore.h"
#import <AVFoundation/AVFoundation.h>
#import "MGSongEffects.h"

NSString *const MGSongPlaybackChanged = @"com.custom.mangaglass.playbackChanged";

@implementation MGSongPlayer {
    AVAudioEngine *_engine;
    AVAudioFile *_file;
    AVAudioPlayerNode *_node;
    AVAudioUnitVarispeed *_speed;
    AVAudioUnitEQ *_eq;
    NSUInteger _generation;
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
- (void)notify { [NSNotificationCenter.defaultCenter postNotificationName:MGSongPlaybackChanged object:self]; }
- (void)stop {
    if (!_engine) return;
    ++_generation;
    [NSNotificationCenter.defaultCenter removeObserver:self name:AVAudioEngineConfigurationChangeNotification object:_engine];
    [_node stop];
    [_engine stop];
    _engine = nil; _node = nil; _file = nil; _speed = nil; _eq = nil; _songID = nil;
    [self notify];
}
- (void)apply:(NSDictionary *)song {
    if (![_songID isEqual:song[@"id"]]) return;
    MGSongEffects effects = MGNormalizeEffects([song[@"rate"] floatValue], [song[@"bass"] floatValue]);
    _speed.rate = effects.rate;
    _speed.bypass = effects.rate == 1;
    _eq.bands.firstObject.gain = effects.bass;
    // Reserve headroom equal to the shelf boost so full-scale bass stays clean.
    _eq.globalGain = -effects.bass;
    _eq.bypass = effects.bass == 0;
}
- (BOOL)toggle:(NSDictionary *)song error:(NSError **)error {
    if ([_songID isEqual:song[@"id"]]) {
        if (self.playing) {
            [_node pause]; [_engine pause];
        } else {
            if (![_engine startAndReturnError:error]) { [self stop]; return NO; }
            [_node play];
        }
        [self notify]; return YES;
    }
    [self stop];
    NSURL *url = [MGSongStore.shared audioURL:song];
    if (!url) return NO;
    AVAudioFile *file = [[AVAudioFile alloc] initForReading:url error:error];
    if (!file) return NO;
    AVAudioEngine *engine = [AVAudioEngine new];
    AVAudioFormat *output = [engine.outputNode outputFormatForBus:0];
    if (output.sampleRate <= 0 || !output.channelCount) {
        if (error) *error = [NSError errorWithDomain:@"MangaGlass.Audio" code:1 userInfo:@{NSLocalizedDescriptionKey:@"Connect an audio output and try again."}];
        return NO;
    }
    _engine = engine; _file = file; _node = [AVAudioPlayerNode new];
    _speed = [AVAudioUnitVarispeed new]; _eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:1];
    [_engine attachNode:_node]; [_engine attachNode:_speed]; [_engine attachNode:_eq];
    AVAudioFormat *format = _file.processingFormat;
    [_engine connect:_node to:_speed format:format];
    [_engine connect:_speed to:_eq format:format];
    [_engine connect:_eq to:_engine.mainMixerNode format:format];
    AVAudioUnitEQFilterParameters *band = _eq.bands.firstObject;
    band.filterType = AVAudioUnitEQFilterTypeLowShelf;
    band.frequency = 140; band.bypass = NO;
    _songID = [song[@"id"] copy];
    [self apply:song];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(configurationChanged:) name:AVAudioEngineConfigurationChangeNotification object:_engine];
    if (![_engine startAndReturnError:error]) { [self stop]; return NO; }
    NSUInteger generation = ++_generation;
    __weak typeof(self) weakSelf = self;
    [_node scheduleFile:_file atTime:nil completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) {
        (void)type;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) owner = weakSelf;
            if (owner && owner->_generation == generation) [owner stop];
        });
    }];
    [_node play]; [self notify];
    return YES;
}
@end
