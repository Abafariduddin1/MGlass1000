#import "MGSongStore.h"
#import <AVFoundation/AVFoundation.h>

static NSError *MGSongError(NSString *message) {
    return [NSError errorWithDomain:@"MangaGlass.Songs" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
static NSURL *MGMetadataURL(NSURL *folder) { return [folder URLByAppendingPathComponent:@"song.plist"]; }

static NSString *const MGTrackEffectsDefaults = @"com.custom.mangaglass.trackEffects";
NSString *const MGTrackEffectsChanged = @"com.custom.mangaglass.trackEffectsChanged";

NSString *MGSpotifyTrackKey(id value) {
    if ([value isKindOfClass:NSURL.class]) value=[value absoluteString];
    else if (![value isKindOfClass:NSString.class] && [value respondsToSelector:@selector(absoluteString)]) value=[value absoluteString];
    if (![value isKindOfClass:NSString.class]) return nil;
    NSString *raw=value, *identifier=nil;
    if ([raw hasPrefix:@"spotify:track:"]) identifier=[raw substringFromIndex:14];
    else {
        NSURLComponents *url=[NSURLComponents componentsWithString:raw];
        if ([url.host.lowercaseString isEqual:@"open.spotify.com"] && [url.path hasPrefix:@"/track/"])
            identifier=[url.path substringFromIndex:7];
    }
    NSCharacterSet *valid=[NSCharacterSet characterSetWithCharactersInString:@"0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"];
    if (identifier.length!=22 || [identifier rangeOfCharacterFromSet:valid.invertedSet].location!=NSNotFound) return nil;
    return [@"spotify:track:" stringByAppendingString:identifier];
}
static BOOL MGMetadataMatches(NSString *left, NSString *right) {
    if (!left.length || !right.length) return NO;
    return [left compare:right options:NSCaseInsensitiveSearch|NSWidthInsensitiveSearch]==NSOrderedSame;
}
static NSString *MGPrimaryArtist(NSString *artist) {
    if (![artist isKindOfClass:NSString.class] || !artist.length) return @"";
    NSString *trimmed = [artist stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    for (NSString *sep in @[@",", @" & ", @" · ", @" feat.", @" ft."]) {
        NSRange r = [trimmed rangeOfString:sep options:NSCaseInsensitiveSearch];
        if (r.location != NSNotFound && r.location > 0) {
            trimmed = [[trimmed substringToIndex:r.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
    }
    return trimmed;
}
static BOOL MGArtistMatches(NSString *left, NSString *right) {
    if (MGMetadataMatches(left, right)) return YES;
    NSString *a = MGPrimaryArtist(left), *b = MGPrimaryArtist(right);
    return a.length > 0 && b.length > 0 && MGMetadataMatches(a, b);
}
NSDictionary *MGTrackEffectsFor(NSString *track, NSString *title, NSString *artist) {
    NSDictionary *all=[NSUserDefaults.standardUserDefaults dictionaryForKey:MGTrackEffectsDefaults];
    NSString *identifier=MGSpotifyTrackKey(track);
    if (identifier && all[identifier]) return all[identifier];
    if (!title.length) return nil;
    NSDictionary *exact=nil;
    BOOL exactAmbiguous=NO;
    for (NSDictionary *entry in all.allValues) {
        if (!MGMetadataMatches(entry[@"title"],title) || !MGMetadataMatches(entry[@"artist"],artist)) continue;
        if (exact) { exactAmbiguous=YES; break; }
        exact=entry;
    }
    if (exactAmbiguous) return nil;
    if (exact) return exact;
    if (!artist.length) return nil;
    NSDictionary *primary=nil;
    for (NSDictionary *entry in all.allValues) {
        if (!MGMetadataMatches(entry[@"title"],title) || !MGArtistMatches(entry[@"artist"],artist)) continue;
        if (primary) return nil;
        primary=entry;
    }
    return primary;
}
void MGSaveTrackEffects(NSString *track, NSDictionary *song) {
    NSString *title = [song[@"captureTitle"] isKindOfClass:NSString.class] && [song[@"captureTitle"] length]
        ? song[@"captureTitle"] : ([song[@"title"] isKindOfClass:NSString.class] ? song[@"title"] : @"");
    NSString *artist = [song[@"captureArtist"] isKindOfClass:NSString.class] && [song[@"captureArtist"] length]
        ? song[@"captureArtist"] : ([song[@"artist"] isKindOfClass:NSString.class] ? song[@"artist"] : @"");
    NSString *identifier=MGSpotifyTrackKey(track);
    if (!identifier) {
        if (!title.length) return;
        identifier=[NSString stringWithFormat:@"meta:%@|%@", title.lowercaseString, artist.lowercaseString];
    }
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *all=[[defaults dictionaryForKey:MGTrackEffectsDefaults] mutableCopy] ?: [NSMutableDictionary dictionary];
    all[identifier]=@{@"title":title,
        @"artist":artist, @"rate":song[@"rate"] ?: @1,
        @"bass":song[@"bass"] ?: @0, @"eq":song[@"eq"] ?: @0};
    [defaults setObject:all forKey:MGTrackEffectsDefaults];
    void (^notify)(void) = ^{
        [NSNotificationCenter.defaultCenter postNotificationName:MGTrackEffectsChanged object:nil userInfo:@{@"track":identifier}];
    };
    if (NSThread.isMainThread) notify();
    else dispatch_async(dispatch_get_main_queue(), notify);
}
NSDictionary *MGFindCapturedTrack(NSArray<NSDictionary *> *songs, NSString *track, NSString *title, NSString *artist) {
    NSString *identifier=MGSpotifyTrackKey(track);
    NSDictionary *fallback=nil; BOOL ambiguous=NO;
    for (NSDictionary *song in songs) {
        NSString *captureKey=song[@"captureKey"];
        if (!captureKey.length) continue;
        NSString *captured=MGSpotifyTrackKey(captureKey);
        if (identifier && [captured isEqual:identifier]) return song;
        if (captured) continue;
        if (!MGMetadataMatches(song[@"captureTitle"] ?: song[@"title"],title) ||
            !MGMetadataMatches(song[@"captureArtist"] ?: song[@"artist"],artist)) continue;
        ambiguous=fallback!=nil; fallback=song;
    }
    return ambiguous ? nil : fallback;
}

@implementation MGSongStore {
    NSURL *_directory;
    dispatch_queue_t _queue;
}
+ (instancetype)shared {
    static MGSongStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        store = [[self alloc] initWithDirectory:[support URLByAppendingPathComponent:@"MangaGlass/Songs" isDirectory:YES]];
    });
    return store;
}
- (instancetype)initWithDirectory:(NSURL *)directory {
    if ((self = [super init])) {
        _directory = directory;
        _queue = dispatch_queue_create("com.custom.mangaglass.songs", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
- (NSURL *)folder:(NSDictionary *)song {
    NSString *identifier = song[@"id"];
    if (![identifier isKindOfClass:NSString.class] || ![[NSUUID alloc] initWithUUIDString:identifier]) return nil;
    return [_directory URLByAppendingPathComponent:identifier isDirectory:YES];
}
- (NSURL *)audioURL:(NSDictionary *)song {
    NSString *file = song[@"file"];
    if (![file isKindOfClass:NSString.class] || ![file.lastPathComponent isEqualToString:file] || ![file hasPrefix:@"audio."]) return nil;
    return [[self folder:song] URLByAppendingPathComponent:file];
}
- (NSURL *)orderURL { return [_directory URLByAppendingPathComponent:@"order.plist"]; }
- (NSArray *)readList:(NSError **)error {
    NSFileManager *manager = NSFileManager.defaultManager;
    if (![manager createDirectoryAtURL:_directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    NSArray *folders = [manager contentsOfDirectoryAtURL:_directory includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:error];
    if (!folders) return nil;
    NSMutableArray *songs = [NSMutableArray array];
    for (NSURL *folder in folders) {
        NSDictionary *song = [NSDictionary dictionaryWithContentsOfURL:MGMetadataURL(folder) error:NULL];
        if ([song[@"id"] isEqual:folder.lastPathComponent] && [self audioURL:song] && [song[@"title"] isKindOfClass:NSString.class]) [songs addObject:song];
    }
    NSArray<NSString *> *order = [NSArray arrayWithContentsOfURL:[self orderURL] error:NULL];
    NSMutableDictionary<NSString *, NSNumber *> *positions = [NSMutableDictionary dictionary];
    if ([order isKindOfClass:NSArray.class]) {
        for (NSUInteger i = 0; i < order.count; i++) {
            if ([order[i] isKindOfClass:NSString.class]) positions[order[i]] = @(i);
        }
    }
    [songs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSNumber *posA = positions[a[@"id"]], *posB = positions[b[@"id"]];
        if (posA && posB) return [posA compare:posB];
        if (posA) return NSOrderedAscending;
        if (posB) return NSOrderedDescending;
        return [a[@"title"] localizedStandardCompare:b[@"title"]];
    }];
    return songs;
}
- (void)list:(void (^)(NSArray<NSDictionary *> *, NSError *))completion {
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSArray *songs = [self readList:&error];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(songs, error); });
    });
}
- (NSDictionary *)copyAudio:(NSURL *)url name:(NSString *)name driveID:(NSString *)driveID details:(NSDictionary *)details error:(NSError **)error {
    NSFileManager *manager = NSFileManager.defaultManager;
    if (![manager createDirectoryAtURL:_directory withIntermediateDirectories:YES attributes:nil error:error]) return nil;
    if (driveID.length || details[@"captureKey"]) {
        NSArray *songs = [self readList:error];
        if (!songs) return nil;
        for (NSDictionary *song in songs) if ([song[@"driveID"] isEqual:driveID] || [song[@"captureKey"] isEqual:details[@"captureKey"]]) return song;
    }
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSURL *staging = [_directory URLByAppendingPathComponent:[@"." stringByAppendingString:identifier] isDirectory:YES];
    if (![manager createDirectoryAtURL:staging withIntermediateDirectories:NO attributes:nil error:error]) return nil;
    @try {
        NSString *ext = name.pathExtension.lowercaseString;
        if (!ext.length || ext.length > 12 || [ext rangeOfCharacterFromSet:NSCharacterSet.alphanumericCharacterSet.invertedSet].location != NSNotFound) ext = @"data";
        NSString *file = [@"audio" stringByAppendingPathExtension:ext];
        NSURL *audio = [staging URLByAppendingPathComponent:file];
        if (details) {
            if (![manager moveItemAtURL:url toURL:audio error:error]) return nil;
        } else if (![manager copyItemAtURL:url toURL:audio error:error]) return nil;
        AVAudioFile *source = [[AVAudioFile alloc] initForReading:audio error:error];
        if (!source) return nil;
        AVAudioFormat *format = source.processingFormat;
        if (source.length <= 0 || !format.channelCount || format.channelCount > 2 || format.sampleRate <= 0) {
            *error = MGSongError(@"Choose a mono or stereo audio file with playable audio."); return nil;
        }
        AVAudioPCMBuffer *probe = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format frameCapacity:256];
        if (![source readIntoBuffer:probe error:error]) return nil;
        if (!probe.frameLength) { *error = MGSongError(@"This file contains no readable audio."); return nil; }
        NSString *title = name.stringByDeletingPathExtension;
        NSMutableDictionary *song = [@{@"id":identifier, @"file":file, @"title":title.length ? title : @"Untitled",
            @"artist":@"", @"album":@"", @"rate":@1, @"bass":@0} mutableCopy];
        if (details) {
            song[@"captureTitle"]=details[@"title"] ?: @"";
            song[@"captureArtist"]=details[@"artist"] ?: @"";
            for (NSString *key in @[@"captureKey", @"title", @"artist", @"album"]) if (details[key]) song[key] = details[key];
            NSDictionary *effects=MGTrackEffectsFor(details[@"captureKey"],details[@"title"],details[@"artist"]);
            for (NSString *key in @[@"rate",@"bass",@"eq"]) if (effects[key]) song[key]=effects[key];
            if (![staging setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:error]) return nil;
        }
        if (driveID.length) song[@"driveID"] = driveID;
        if (![song writeToURL:MGMetadataURL(staging) error:error]) return nil;
        if (![manager moveItemAtURL:staging toURL:[self folder:song] error:error]) return nil;
        return [song copy];
    } @finally {
        [manager removeItemAtURL:staging error:NULL];
    }
}
- (void)importURL:(NSURL *)url name:(NSString *)name driveID:(NSString *)driveID completion:(void (^)(NSDictionary *, NSError *))completion {
    dispatch_async(_queue, ^{
        BOOL scoped = [url startAccessingSecurityScopedResource];
        __block NSDictionary *song = nil;
        __block NSError *failure = nil;
        NSError *coordination = nil;
        NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
        [coordinator coordinateReadingItemAtURL:url options:0 error:&coordination byAccessor:^(NSURL *readable) {
            NSError *readError = nil;
            song = [self copyAudio:readable name:name driveID:driveID details:nil error:&readError];
            failure = readError;
        }];
        if (scoped) [url stopAccessingSecurityScopedResource];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(song, failure ?: coordination); });
    });
}
- (void)importCapture:(NSURL *)url details:(NSDictionary *)details completion:(void (^)(NSDictionary *, NSError *))completion {
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSDictionary *song = [self copyAudio:url name:url.lastPathComponent driveID:nil details:details error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(song, error); });
    });
}
- (void)save:(NSDictionary *)song completion:(void (^)(NSError *))completion {
    NSDictionary *snapshot = [song copy];
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSURL *folder = [self folder:snapshot];
        if (!folder) error = MGSongError(@"Song identity is missing.");
        else [snapshot writeToURL:MGMetadataURL(folder) error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{ if (!error) [NSNotificationCenter.defaultCenter postNotificationName:@"MGSongLibraryEdited" object:nil]; completion(error); });
    });
}
- (void)remove:(NSDictionary *)song completion:(void (^)(NSError *))completion {
    dispatch_async(_queue, ^{
        NSError *error = nil;
        NSURL *folder = [self folder:song];
        if (!folder) error = MGSongError(@"Song identity is missing.");
        else [NSFileManager.defaultManager removeItemAtURL:folder error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{ if (!error) [NSNotificationCenter.defaultCenter postNotificationName:@"MGSongLibraryEdited" object:nil]; if (completion) completion(error); });
    });
}
- (void)saveOrder:(NSArray<NSString *> *)songIDs completion:(void (^)(NSError *))completion {
    NSArray<NSString *> *snapshot = [songIDs copy] ?: @[];
    dispatch_async(_queue, ^{
        NSError *error = nil;
        if ([NSFileManager.defaultManager createDirectoryAtURL:self->_directory withIntermediateDirectories:YES attributes:nil error:&error]) {
            [snapshot writeToURL:[self orderURL] error:&error];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!error) [NSNotificationCenter.defaultCenter postNotificationName:@"MGSongLibraryEdited" object:nil];
            if (completion) completion(error);
        });
    });
}
@end
