#import "../MGSongStore.h"
#import <Foundation/Foundation.h>

static void check(BOOL passed, NSString *description) {
    if (!passed) { NSLog(@"Failed: %@", description); exit(1); }
}
// Store callbacks arrive on main. Pump that run loop just as UIKit does.
static void await(void (^start)(void (^finish)(void))) {
    __block BOOL done = NO;
    start(^{ done = YES; });
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!done && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    check(done, @"store operation completed before timeout");
}
static NSDictionary *importSong(MGSongStore *store, NSURL *file, NSString *driveID) {
    __block NSDictionary *record = nil;
    await(^(void (^finish)(void)) {
        [store importURL:file name:@"Test song.wav" driveID:driveID completion:^(NSDictionary *song, NSError *error) {
            check(!error && song, error.localizedDescription ?: @"import playable audio");
            record = song; finish();
        }];
    });
    return record;
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSURL *sandbox = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]] isDirectory:YES];
        NSURL *source = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[2]]];
        MGSongStore *store = [[MGSongStore alloc] initWithDirectory:sandbox];
        NSDictionary *local = importSong(store, source, nil), *drive = importSong(store, source, @"drive-1");
        check(![local[@"id"] isEqual:drive[@"id"]], @"same title retains distinct identities");
        check([importSong(store, source, @"drive-1")[@"id"] isEqual:drive[@"id"]], @"reopening Drive song keeps its identity");
        NSMutableDictionary *edited = [local mutableCopy];
        [edited addEntriesFromDictionary:@{@"title":@"Renamed", @"artist":@"Writer", @"album":@"Record", @"rate":@1.45, @"bass":@8.5}];
        await(^(void (^finish)(void)) {
            [store save:edited completion:^(NSError *error) { check(!error, @"save metadata and custom preset"); finish(); }];
        });
        MGSongStore *reopened = [[MGSongStore alloc] initWithDirectory:sandbox];
        await(^(void (^finish)(void)) {
            [reopened list:^(NSArray *songs, NSError *error) {
                check(!error && songs.count == 2 && [songs containsObject:edited] && [songs containsObject:drive],
                    @"renamed song and exact settings survive reopening and second song stays original");
                finish();
            }];
        });
        NSURL *invalid = [sandbox URLByAppendingPathComponent:@"invalid.wav"];
        [@"invalid" writeToURL:invalid atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        await(^(void (^finish)(void)) {
            [reopened importURL:invalid name:@"broken.wav" driveID:nil completion:^(NSDictionary *song, NSError *error) {
                check(!song && error, @"reject corrupt audio"); finish();
            }];
        });
        await(^(void (^finish)(void)) {
            [reopened remove:edited completion:^(NSError *error) { check(!error, @"delete imported copy"); finish(); }];
        });
        await(^(void (^finish)(void)) {
            [reopened list:^(NSArray *songs, NSError *error) {
                check(!error && songs.count == 1 && [songs.firstObject isEqual:drive], @"failed imports and deleted songs are absent"); finish();
            }];
        });
        check([source checkResourceIsReachableAndReturnError:NULL] && ![[store audioURL:local] checkResourceIsReachableAndReturnError:NULL], @"original source survives deleting imported copy");
        NSDictionary *details = @{@"title":@"Sound check", @"artist":@"Fixture", @"album":@"Tests", @"captureKey":@"fixture:01"};
        __block NSString *captureID = nil;
        for (int attempt = 0; attempt < 2; ++attempt) {
            NSURL *temp = [sandbox URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"wav"]];
            check([NSFileManager.defaultManager copyItemAtURL:source toURL:temp error:NULL], @"stage captured fixture");
            await(^(void (^finish)(void)) {
                [reopened importCapture:temp details:details completion:^(NSDictionary *song, NSError *error) {
                    check(!error && [song[@"title"] isEqual:@"Sound check"] && [song[@"captureKey"] isEqual:@"fixture:01"], @"commit capture metadata");
                    check(!captureID || [captureID isEqual:song[@"id"]], @"capture deduplication");
                    captureID = song[@"id"];
                    check([[reopened audioURL:song] checkResourceIsReachableAndReturnError:NULL], @"recording available for offline playback");
                    finish();
                }];
            });
            [NSFileManager.defaultManager removeItemAtURL:temp error:NULL];
        }
        puts("Song import, editing, persistence, corruption handling and removal passed.");
    }
    return 0;
}
