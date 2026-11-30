#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>

// Used exclusively on the sample queue. Keep the input PCM at its delivered format.
@interface MGTrackRecording : NSObject
@property(nonatomic, strong) NSDictionary *details;
@property(nonatomic, strong) NSURL *url;
@property(nonatomic, strong) AVAudioFile *file;
@property(nonatomic, strong) AVAudioFormat *format;
@property(nonatomic) double seconds, duration, audible, expectedPTS;
@property(nonatomic, copy) NSString *failure;
- (void)append:(CMSampleBufferRef)sample;
@end

