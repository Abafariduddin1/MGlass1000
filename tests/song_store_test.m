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
            [reopened saveOrder:@[drive[@"id"], edited[@"id"]] completion:^(NSError *error) {
                check(!error, @"save custom song order");
                finish();
            }];
        });
        await(^(void (^finish)(void)) {
            [reopened list:^(NSArray *songs, NSError *error) {
                check(!error && songs.count == 2 && [songs[0] isEqual:drive] && [songs[1] isEqual:edited],
                    @"renamed song, exact settings, and custom order survive reopening");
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
        NSString *first=@"spotify:track:0000000000000000000001", *second=@"spotify:track:0000000000000000000002";
        NSURL *link=[NSURL URLWithString:@"https://open.spotify.com/track/0000000000000000000001?si=example"];
        check([MGSpotifyTrackKey(link) isEqual:first] && !MGSpotifyTrackKey(@"spotify:playlist:0000000000000000000001"), @"track links normalize and playlist links are ignored");
        MGSaveTrackEffects(first,@{@"title":@"Song", @"artist":@"Artist", @"rate":@1.25, @"bass":@6, @"eq":@1});
        MGSaveTrackEffects(second,@{@"title":@"Song", @"artist":@"Artist", @"rate":@.75, @"bass":@1, @"eq":@8});
        check([MGTrackEffectsFor(first,nil,nil)[@"eq"] isEqual:@1] &&
              [MGTrackEffectsFor(second,nil,nil)[@"rate"] isEqual:@.75], @"track presets are independent even with identical metadata");
        check(!MGTrackEffectsFor(nil,@"Song",@"Artist"), @"ambiguous metadata does not select a preset");
        NSDictionary *capturedOne=@{@"captureKey":first,@"title":@"Song",@"artist":@"Artist"};
        NSDictionary *capturedTwo=@{@"captureKey":@"legacy", @"title":@"Song",@"artist":@"Artist"};
        check([MGFindCapturedTrack(@[capturedTwo,capturedOne],first,@"Song",@"Artist") isEqual:capturedOne],
              @"exact Spotify identity wins over a legacy metadata match");
        check(!MGFindCapturedTrack(@[capturedOne],second,@"Song",@"Artist"), @"a different identified edition is never used");
        NSURL *trackFixture=[sandbox URLByAppendingPathComponent:@"spotify-track.wav"];
        check([NSFileManager.defaultManager copyItemAtURL:source toURL:trackFixture error:NULL], @"stage Spotify track fixture");
        await(^(void (^finish)(void)) {
            [reopened importCapture:trackFixture details:@{@"captureKey":first,@"title":@"Song",@"artist":@"Artist"}
                completion:^(NSDictionary *song, NSError *error) {
                    check(!error && [song[@"rate"] isEqual:@1.25] && [song[@"bass"] isEqual:@6] && [song[@"eq"] isEqual:@1],
                          @"a later recording inherits the saved effects for that track");
                    finish();
            }];
        });
        [NSUserDefaults.standardUserDefaults removeObjectForKey:@"com.custom.mangaglass.trackEffects"];
        puts("Song import and per-track effects persistence passed.");
    }
    return 0;
}
