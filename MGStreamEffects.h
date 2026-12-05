#import <UIKit/UIKit.h>

@class AVAudioEngine;

typedef void (*MGStreamCaptureSink)(void *ctx, float *const *channels, int channelCount, double sampleRate, size_t frames);

// Installs live audio hooks (AudioUnit, AUGraph, AudioQueue, AVAudioEngine),
// MPRemoteCommand pause interception, now-playing track effect sync,
// offline auto-fallback, and local/Spotify playback arbitration.
void MGStreamEffectsStart(void);

// Excludes MangaGlass's own AVAudioEngine from stream interception.
void MGStreamMarkPrivateEngine(AVAudioEngine *engine);

// Live preview while dragging controls in the effects editor. Applies only if
// the edited track matches Spotify's current now-playing track.
void MGStreamPreview(NSString *track, NSString *title, NSString *artist, NSDictionary *effects);
void MGStreamEndPreview(void);

// Diagnostic status string for the effects editor.
NSString *MGStreamEffectsStatus(void);

// Direct silent capture sink hooks (clean pre-DSP PCM from active audio tap).
BOOL MGStreamTapAvailable(void);
void MGStreamSetCaptureSink(MGStreamCaptureSink sink, void *ctx, BOOL muteSpeakers);

// Pauses Spotify via captured MPRemoteCommand pause handler + UI Pause fallback.
void MGPauseSpotifyPlayback(void);

// Spotify's native mini-player view and frame in `window` coordinates, or nil / CGRectNull.
UIView *MGSpotifyMiniPlayerView(UIWindow *window, CGFloat dockTop);
CGRect MGSpotifyMiniPlayerFrame(UIWindow *window, CGFloat dockTop);
