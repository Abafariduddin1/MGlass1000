#import <UIKit/UIKit.h>

@interface MGMusicViewController : UITableViewController
// When supplied, open (or import once) this Drive audio file.
@property(nonatomic, copy) NSDictionary *driveItem;
@end

void MGShowCurrentSongEffects(UIViewController *presenter);

void MGShowSongEffects(UIWindow *window, NSDictionary *song);

void MGShowPlaylistTrackEffects(UIWindow *window, NSString *track, NSString *title, NSString *artist);

NSString *MGInstalledBuildDisplay(void);
