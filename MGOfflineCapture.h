#import <Foundation/Foundation.h>

extern NSString *const MGCapturedSongSaved;
@interface MGOfflineCapture : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) BOOL enabled;
@property (nonatomic, readonly) BOOL usingTapCapture;
@property (nonatomic) BOOL silentMode;
@property (nonatomic) BOOL wifiOnly;
@property (nonatomic) BOOL preferReplayKit;
@property (nonatomic, readonly, copy) NSString *status;
@property (nonatomic, readonly, copy) NSString *lastResult;
- (void)start;
- (void)stop;
- (void)forgetSong:(NSDictionary *)song;
@end
