#import "MGOfflineCapture.h"
#import "MGCaptureRules.h"
#import "MGTrackRecording.h"
#import "MGSongStore.h"
#import "MGSongPlayer.h"
#import <AVFoundation/AVFoundation.h>
#import <MediaPlayer/MediaPlayer.h>
#import <Network/Network.h>
#import <ReplayKit/ReplayKit.h>
#import <UIKit/UIKit.h>
#include <math.h>

NSString *const MGCapturedSongSaved = @"MGCapturedSongSaved";

typedef NS_ENUM(NSInteger, MGSessionState) { MGIdle, MGStarting, MGRunning, MGStopping };

@implementation MGOfflineCapture {
    nw_path_monitor_t _network;
    BOOL _wifi, _indexReady;
    MGSessionState _state;
    NSTimer *_timer;
    NSUInteger _generation;
    dispatch_queue_t _samples;
    // Only the sample queue accesses these three fields.
    MGTrackRecording *_track;
    NSUInteger _buffers, _acceptGeneration;
    NSString *_key, *_message;
    double _elapsed, _changedAt, _lastPoll;
    NSMutableSet *_saved;
    NSURL *_temporary;
}
+ (instancetype)shared {
    static MGOfflineCapture *capture;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ capture = [self new]; });
    return capture;
}
- (instancetype)init {
    if ((self = [super init])) {
        _samples = dispatch_queue_create("com.custom.mangaglass.capture", DISPATCH_QUEUE_SERIAL);
        _temporary = [[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:@"MangaGlassCapture" isDirectory:YES];
        [NSFileManager.defaultManager removeItemAtURL:_temporary error:NULL];
        _network = nw_path_monitor_create();
        nw_path_monitor_set_queue(_network, dispatch_get_main_queue());
        nw_path_monitor_set_update_handler(_network, ^(nw_path_t path) {
            self->_wifi = nw_path_get_status(path) == nw_path_status_satisfied &&
                nw_path_uses_interface_type(path, nw_interface_type_wifi) &&
                !nw_path_uses_interface_type(path, nw_interface_type_cellular);
            [self reconcile];
        });
        nw_path_monitor_start(_network);
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(foreground:) name:UIApplicationDidBecomeActiveNotification object:nil];
    }
    return self;
}
- (void)foreground:(NSNotification *)note { (void)note; [self reconcile]; }
- (NSString *)status { return _message ?: @"Recording is off."; }
- (void)start {
    if (_enabled) return;
    _enabled = YES; _indexReady = NO; _message = @"Checking local songs…";
    NSUInteger generation = ++_generation;
    [MGSongStore.shared list:^(NSArray *songs, NSError *error) {
        if (!self->_enabled || generation != self->_generation) return;
        if (error) { self->_lastResult = error.localizedDescription; [self stop]; return; }
        self->_saved = [NSMutableSet set];
        for (NSDictionary *song in songs) if (song[@"captureKey"]) [self->_saved addObject:song[@"captureKey"]];
        self->_indexReady = YES;
        [self reconcile];
    }];
}
- (void)forgetSong:(NSDictionary *)song {
    if (song[@"captureKey"]) [_saved removeObject:song[@"captureKey"]];
}
- (void)stop {
    _enabled = NO;
    [self reconcile];
}
- (void)finishTrack:(BOOL)allowSave reason:(NSString *)reason {
    __block MGTrackRecording *track;
    dispatch_sync(_samples, ^{
        track = self->_track; self->_track = nil;
        track.file = nil; // Close the CAF header before validation and import.
    });
    if (!track) return;
    if (allowSave && !track.failure && MGCaptureComplete(track.seconds, track.duration, track.audible)) {
        NSString *key = track.details[@"captureKey"];
        [_saved addObject:key];
        [MGSongStore.shared importCapture:track.url details:track.details completion:^(NSDictionary *song, NSError *error) {
            [NSFileManager.defaultManager removeItemAtURL:track.url error:NULL];
            if (error || !song) {
                [self->_saved removeObject:key]; self->_lastResult = error.localizedDescription ?: @"Could not save song.";
            } else {
                [self->_saved addObject:key];
                self->_lastResult = [NSString stringWithFormat:@"Saved %@.", song[@"title"]];
                [NSNotificationCenter.defaultCenter postNotificationName:MGCapturedSongSaved object:song];
            }
        }];
    } else {
        NSString *cause = track.failure ?: reason;
        if (!cause) cause = track.seconds == 0 ? @"No app audio arrived." :
            track.audible < 0.25 ? @"The delivered audio was silent." : @"Track length did not match.";
        _lastResult = [NSString stringWithFormat:@"%@ · %.1f / %.1f s · %@", track.details[@"title"], track.seconds, track.duration, cause];
        [NSFileManager.defaultManager removeItemAtURL:track.url error:NULL];
    }
}
- (void)reconcile {
    if (!_enabled || !_wifi) {
        _message = _enabled ? @"Waiting for Wi-Fi." : @"Recording is off.";
        [self finishTrack:!_enabled && _wifi reason:_wifi ? @"Session stopped." : @"Wi-Fi disconnected."];
        if (_state == MGRunning) [self stopSession];
        return;
    }
    if (!_indexReady || _state != MGIdle) return;
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        _message = @"Open the app to start capture."; return;
    }
    RPScreenRecorder *recorder = RPScreenRecorder.sharedRecorder;
    if (!recorder.available || recorder.recording) {
        _lastResult = @"iOS capture is unavailable or another recording is active."; [self stop]; return;
    }
    NSError *error = nil;
    if (![NSFileManager.defaultManager createDirectoryAtURL:_temporary withIntermediateDirectories:YES attributes:nil error:&error]) {
        _lastResult = error.localizedDescription; [self stop]; return;
    }
    _state = MGStarting; _message = @"Waiting for iOS recording approval…";
    NSUInteger token = ++_generation;
    recorder.microphoneEnabled = NO;
    [recorder startCaptureWithHandler:^(CMSampleBufferRef sample, RPSampleBufferType type, NSError *sampleError) {
        if (sampleError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (token == self->_generation && self->_enabled) { [self finishTrack:NO reason:sampleError.localizedDescription]; self->_lastResult = sampleError.localizedDescription; [self stop]; }
            }); return;
        }
        if (!sample || type != RPSampleBufferTypeAudioApp || !CMSampleBufferDataIsReady(sample)) return;
        dispatch_sync(self->_samples, ^{
            if (self->_acceptGeneration != token) return;
            self->_buffers++;
            [self->_track append:sample];
        });
    } completionHandler:^(NSError *failure) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_state = failure ? MGIdle : MGRunning;
            if (failure) { self->_lastResult = failure.localizedDescription; [self stop]; return; }
            if (!self->_enabled || !self->_wifi || token != self->_generation) { [self stopSession]; return; }
            dispatch_sync(self->_samples, ^{ self->_buffers = 0; self->_acceptGeneration = token; });
            self->_key = nil; self->_elapsed = NAN;
            [self pollInitial:YES];
            self->_timer = [NSTimer timerWithTimeInterval:0.20 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
            [NSRunLoop.mainRunLoop addTimer:self->_timer forMode:NSRunLoopCommonModes];
        });
    }];
}
- (void)stopSession {
    [_timer invalidate]; _timer = nil; _state = MGStopping;
    dispatch_sync(_samples, ^{ self->_acceptGeneration = 0; });
    [RPScreenRecorder.sharedRecorder stopCaptureWithHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_state = MGIdle;
            if (error) self->_lastResult = error.localizedDescription;
            [self reconcile];
        });
    }];
}
- (void)tick:(NSTimer *)timer {
    (void)timer;
    if (!RPScreenRecorder.sharedRecorder.recording) {
        _lastResult = @"iOS ended the recording session."; [self finishTrack:NO reason:_lastResult]; [self stop]; return;
    }
    [self pollInitial:NO];
}
- (void)pollInitial:(BOOL)initial {
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo;
    NSString *title = info[MPMediaItemPropertyTitle], *artist = info[MPMediaItemPropertyArtist] ?: @"";
    NSString *album = info[MPMediaItemPropertyAlbumTitle] ?: @"";
    double duration = [info[MPMediaItemPropertyPlaybackDuration] doubleValue];
    NSNumber *position = info[MPNowPlayingInfoPropertyElapsedPlaybackTime];
    double elapsed = position ? position.doubleValue : NAN;
    NSNumber *speed = info[MPNowPlayingInfoPropertyPlaybackRate];
    NSString *key = info[MPNowPlayingInfoPropertyExternalContentIdentifier];
    if (!key.length && title.length && isfinite(duration) && duration > 0 && duration <= 3600) {
        NSArray *identity = @[title, artist, album, @(llround(duration * 100))];
        key = [[NSJSONSerialization dataWithJSONObject:identity options:0 error:NULL] base64EncodedStringWithOptions:0];
    }
    double now = NSProcessInfo.processInfo.systemUptime;
    BOOL gap = !initial && now - _lastPoll > 1.0;
    _lastPoll = now;
    if (gap) [self finishTrack:NO reason:@"Track monitoring was interrupted."];
    BOOL changed = ![_key isEqual:key];
    BOOL seek = !changed && isfinite(_elapsed) && _elapsed >= 0 && MGCaptureSeek(_elapsed, elapsed, now - _changedAt);
    BOOL reset = seek && elapsed < _elapsed;
    BOOL local = MGSongPlayer.shared.playing;
    BOOL ordinary = !local && position && (!speed || fabs(speed.doubleValue - 1) < 0.001);
    if (changed || seek || !ordinary) [self finishTrack:!local && (!seek || reset) reason:seek ? @"Playback position changed." : nil];
    if (changed || elapsed != _elapsed) _changedAt = now;
    BOOL resumed = _elapsed < 0 && ordinary;
    _key = key; _elapsed = ordinary ? elapsed : -1;
    __block NSUInteger buffers;
    __block double seconds, audible;
    __block NSString *failure;
    dispatch_sync(_samples, ^{
        buffers = self->_buffers; seconds = self->_track.seconds; audible = self->_track.audible; failure = self->_track.failure;
    });
    if (failure) [self finishTrack:NO reason:failure];
    else if (duration > 0 && seconds >= duration) [self finishTrack:YES reason:nil];
    if (!key.length || !title.length || !isfinite(elapsed) || !MGCaptureCanStart(0, duration)) {
        _message = [NSString stringWithFormat:@"Waiting for track details · %lu app audio buffers", (unsigned long)buffers]; return;
    }
    if ([_saved containsObject:key]) { _message = @"Already saved on this iPhone."; return; }
    if (!ordinary) { _message = @"Waiting for normal playback."; return; }
    if (!gap && !initial && (changed || reset || resumed) && MGCaptureCanStart(elapsed, duration)) {
        NSNumber *capacity = nil;
        [_temporary getResourceValue:&capacity forKey:NSURLVolumeAvailableCapacityForImportantUsageKey error:NULL];
        if (capacity && capacity.longLongValue < 64000000) {
            _lastResult = @"Less than 64 MB available. Free space before recording."; [self stop]; return;
        }
        MGTrackRecording *track = [MGTrackRecording new];
        track.details = @{@"captureKey":key, @"title":title, @"artist":artist, @"album":album};
        track.url = [_temporary URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"caf"]];
        track.duration = duration; track.expectedPTS = NAN;
        dispatch_sync(_samples, ^{ self->_track = track; });
    }
    __block BOOL tracking;
    dispatch_sync(_samples, ^{ tracking = self->_track != nil; });
    _message = tracking ? [NSString stringWithFormat:@"%@ · %.1f / %.1f s received · %@", title, seconds, duration, audible > 0 ? @"signal detected" : @"waiting for sound"] :
        [NSString stringWithFormat:@"Waiting for the next track start · %lu app audio buffers", (unsigned long)buffers];
}
@end
