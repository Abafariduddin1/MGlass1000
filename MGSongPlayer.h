#import <Foundation/Foundation.h>
extern NSString *const MGSongPlaybackChanged;
NSArray<NSString *> *MGEQNames(void);
@interface MGSongPlayer : NSObject
+ (instancetype)shared;
@property(nonatomic, readonly, copy) NSString *songID;
@property(nonatomic, readonly) BOOL playing;
@property(nonatomic, readonly) NSTimeInterval duration;
@property(nonatomic, readonly) NSTimeInterval currentTime;
@property(nonatomic,readonly,copy) NSDictionary *currentSong;
@property(nonatomic) BOOL repeat;
- (BOOL)playSongs:(NSArray<NSDictionary *> *)songs shuffled:(BOOL)shuffle error:(NSError **)error;
- (BOOL)playSongs:(NSArray<NSDictionary *> *)songs startingAt:(NSUInteger)index shuffled:(BOOL)shuffle seekTo:(NSTimeInterval)seconds error:(NSError **)error;
- (BOOL)advance:(NSInteger)step error:(NSError **)error;
- (BOOL)toggle:(NSDictionary *)song error:(NSError **)error;
- (void)seekToTime:(NSTimeInterval)seconds;
- (void)apply:(NSDictionary *)song;
- (void)stop;
@end
