#import "MGSongPlayer.h"
#import "MGSongStore.h"
#import <AVFoundation/AVFoundation.h>
#import "MGSongEffects.h"
#include <stdlib.h>

NSArray<NSString *> *MGEQNames(void) {
    return @[@"Flat",@"Vocal Boost",@"Treble Boost",@"Treble Reducer",@"Bass Boost",@"Bass Reducer",@"V-Shape",@"Warm / Acoustic",@"Spoken Word"];
}
static const float frequencies[] = {32,64,125,250,500,1000,2000,4000,8000,16000};
static const float gains[][10] = {
    {0}, {-2,-2,-1,0,1,3,4,3,1,0}, {0,0,0,0,0,1,2,4,5,6},
    {0,0,0,0,0,0,-1,-3,-4,-5}, {5,6,4,0,-1,0,0,0,0,0},
    {-6,-5,-3,-1,0,0,0,0,0,0}, {5,4,2,-1,-2,-1,1,3,4,5},
    {1,2,2,1,0,0,-1,-1,2,3}, {-6,-5,-3,-1,1,3,4,2,-2,-3}
};

NSString *const MGSongPlaybackChanged = @"com.custom.mangaglass.playbackChanged";

@implementation MGSongPlayer {
    AVAudioEngine *_engine;
    AVAudioFile *_file;
    AVAudioPlayerNode *_node;
    AVAudioUnitVarispeed *_speed;
    AVAudioUnitEQ *_eq;
    NSUInteger _generation;
    NSArray<NSDictionary *> *_queue;
    NSUInteger _position;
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
- (void)stop { _queue=nil; [self resetEngine]; }
- (void)resetEngine {
    if (!_engine) return;
    ++_generation;
    [NSNotificationCenter.defaultCenter removeObserver:self name:AVAudioEngineConfigurationChangeNotification object:_engine];
    [_node stop];
    [_engine stop];
    _engine = nil; _node = nil; _file = nil; _speed = nil; _eq = nil; _songID = nil; _currentSong=nil;
    [self notify];
}
- (void)apply:(NSDictionary *)song {
    if (![_songID isEqual:song[@"id"]]) return;
    MGSongEffects effects = MGNormalizeEffects([song[@"rate"] floatValue], [song[@"bass"] floatValue]);
    _currentSong=[song copy];
    if (_queue.count && [_queue[_position][@"id"] isEqual:song[@"id"]]) {
        NSMutableArray *updated=[_queue mutableCopy]; updated[_position]=_currentSong; _queue=[updated copy];
    }
    _speed.rate = effects.rate;
    _speed.bypass = effects.rate == 1;
    NSInteger preset=[song[@"eq"] integerValue];
    if (preset<0 || preset>8) preset=0;
    float headroom=effects.bass;
    for (NSUInteger i=0;i<10;i++) {
        AVAudioUnitEQFilterParameters *band=_eq.bands[i];
        band.gain=gains[preset][i]; band.bypass=band.gain==0 || frequencies[i]>=_file.processingFormat.sampleRate/2;
        if (!band.bypass) headroom+=MAX(0,band.gain);
    }
    _eq.bands.lastObject.gain=effects.bass;
    _eq.globalGain=-headroom;
    _eq.bypass=preset==0 && effects.bass==0;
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
    _queue=nil;
    return [self startSong:song error:error];
}
- (BOOL)playSongs:(NSArray<NSDictionary *> *)songs shuffled:(BOOL)shuffle error:(NSError **)error {
    if (!songs.count) return NO;
    NSMutableArray *order=[songs mutableCopy];
    if (shuffle) for (NSUInteger i=order.count;i>1;--i)
        [order exchangeObjectAtIndex:i-1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
    _queue=[order copy]; _position=0;
    return [self advance:0 error:error];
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
    return [self startSong:_queue[_position] error:error];
}
- (BOOL)startSong:(NSDictionary *)song error:(NSError **)error {
    [self resetEngine];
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
    _speed = [AVAudioUnitVarispeed new]; _eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:11];
    [_engine attachNode:_node]; [_engine attachNode:_speed]; [_engine attachNode:_eq];
    AVAudioFormat *format = _file.processingFormat;
    [_engine connect:_node to:_speed format:format];
    [_engine connect:_speed to:_eq format:format];
    [_engine connect:_eq to:_engine.mainMixerNode format:format];
    for (NSUInteger i=0;i<10;i++) {
        AVAudioUnitEQFilterParameters *frequencyBand=_eq.bands[i];
        frequencyBand.filterType=AVAudioUnitEQFilterTypeParametric;
        frequencyBand.frequency=frequencies[i]; frequencyBand.bandwidth=1;
    }
    AVAudioUnitEQFilterParameters *band = _eq.bands.lastObject;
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
            if (owner && owner->_generation == generation && ![owner advance:1 error:NULL]) [owner stop];
        });
    }];
    [_node play]; [self notify];
    return YES;
}
@end
