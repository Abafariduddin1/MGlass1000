#import <Foundation/Foundation.h>

@interface MGSongStore : NSObject
+ (instancetype)shared;
- (instancetype)initWithDirectory:(NSURL *)directory;
// Library operations run on a serial queue. Completions arrive on the main thread.
- (void)list:(void (^)(NSArray<NSDictionary *> *, NSError *))completion;
- (void)importURL:(NSURL *)url name:(NSString *)name driveID:(NSString *)driveID
       completion:(void (^)(NSDictionary *, NSError *))completion;
- (void)importCapture:(NSURL *)url details:(NSDictionary *)details completion:(void (^)(NSDictionary *, NSError *))completion;
- (void)save:(NSDictionary *)song completion:(void (^)(NSError *))completion;
- (void)remove:(NSDictionary *)song completion:(void (^)(NSError *))completion;
- (void)saveOrder:(NSArray<NSString *> *)songIDs completion:(void (^)(NSError *))completion;
- (NSURL *)audioURL:(NSDictionary *)song;
@end

extern NSString *const MGTrackEffectsChanged;
NSString *MGSpotifyTrackKey(id value);
NSDictionary *MGTrackEffectsFor(NSString *track, NSString *title, NSString *artist);
void MGSaveTrackEffects(NSString *track, NSDictionary *song);
NSDictionary *MGFindCapturedTrack(NSArray<NSDictionary *> *songs, NSString *track, NSString *title, NSString *artist);
