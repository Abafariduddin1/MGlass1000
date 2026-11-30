#import <Foundation/Foundation.h>
extern NSString *const MGSongPlaybackChanged;
@interface MGSongPlayer : NSObject
+ (instancetype)shared;
@property(nonatomic, readonly, copy) NSString *songID;
@property(nonatomic, readonly) BOOL playing;
- (BOOL)toggle:(NSDictionary *)song error:(NSError **)error;
- (void)apply:(NSDictionary *)song;
- (void)stop;
@end
