#import <UIKit/UIKit.h>

@class AVAudioEngine;

// Installs live audio hooks (AudioUnit, AUGraph, AudioQueue, AVAudioEngine),
// now-playing track effect synchronization, and local/Spotify playback arbitration.
void MGStreamEffectsStart(void);

// Excludes MangaGlass's own AVAudioEngine from stream interception.
void MGStreamMarkPrivateEngine(AVAudioEngine *engine);

// Live preview while dragging controls in the effects editor. Applies only if
// the edited track matches Spotify's current now-playing track.
void MGStreamPreview(NSString *track, NSString *title, NSString *artist, NSDictionary *effects);
void MGStreamEndPreview(void);

// Diagnostic status string for the effects editor.
NSString *MGStreamEffectsStatus(void);

// Frame of Spotify's native mini-player bar in `window` coordinates, or CGRectNull.
CGRect MGSpotifyMiniPlayerFrame(UIWindow *window);
