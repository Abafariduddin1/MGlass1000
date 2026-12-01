#import "MGOfflineRows.h"
#import "MGSongStore.h"
#import "MGSongPlayer.h"
#import "MGMusicViewController.h"
#import <Network/Network.h>
#import <objc/runtime.h>

static char MGRowKey;
static NSArray<NSDictionary *> *MGVisibleSavedSongs(UIView *cell, NSDictionary *start, BOOL entireWindow);
static NSString *MGFold(NSString *text) {
    return [[text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
}

@interface MGOfflineRowButton : UIButton <UIContextMenuInteractionDelegate>
@property(nonatomic,copy) NSDictionary *song;
@property(nonatomic,strong) UILabel *nameLabel, *artistLabel;
@end
@implementation MGOfflineRowButton
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        _nameLabel=[UILabel new]; _artistLabel=[UILabel new];
        [self addSubview:_nameLabel]; [self addSubview:_artistLabel];
        [self addTarget:self action:@selector(playSong) forControlEvents:UIControlEventTouchUpInside];
        [self addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
    } return self;
}
- (void)playSong {
    NSError *error=nil;
    MGSongPlayer *player=MGSongPlayer.shared;
    BOOL ok=[player.songID isEqual:self.song[@"id"]] ? [player toggle:self.song error:&error] :
        [player playSongs:MGVisibleSavedSongs(self.superview,self.song,NO) shuffled:NO error:&error];
    if (!ok) {
        UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,error.localizedDescription ?: @"Could not open saved audio");
    }
}
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                       configurationForMenuAtLocation:(CGPoint)location {
    (void)interaction; (void)location;
    NSArray *songs=MGVisibleSavedSongs(self.superview,self.song,YES);
    if (!songs.count) return nil;
    __weak typeof(self) weakSelf=self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
        (void)suggested;
        UIAction *effects=[UIAction actionWithTitle:@"Audio Effects (EQ, Bass, Speed)" image:[UIImage systemImageNamed:@"slider.horizontal.3"] identifier:nil handler:^(__unused UIAction *action) {
            typeof(self) owner=weakSelf;
            if (owner && owner.window && owner.song) MGShowSongEffects(owner.window, owner.song);
        }];
        UIAction *shuffle=[UIAction actionWithTitle:@"Shuffle saved tracks on screen" image:[UIImage systemImageNamed:@"shuffle"] identifier:nil handler:^(__unused UIAction *action) {
            [MGSongPlayer.shared playSongs:songs shuffled:YES error:NULL];
        }];
        return [UIMenu menuWithTitle:@"" children:@[effects, shuffle]];
    }];
}
@end

@interface MGOfflineRowIndex : NSObject
@property(nonatomic) BOOL offline;
@property(nonatomic,strong) NSDictionary<NSString *,NSArray *> *titles;
@property(nonatomic,strong) NSHashTable<UIView *> *cells;
@property(nonatomic,strong) nw_path_monitor_t monitor;
+ (instancetype)shared;
@end
@implementation MGOfflineRowIndex
+ (instancetype)shared {
    static MGOfflineRowIndex *index; static dispatch_once_t once;
    dispatch_once(&once,^{index=[self new];}); return index;
}
- (void)refreshVisible {
    for (UIView *cell in self.cells.allObjects) if (cell.window) [cell setNeedsLayout];
}
- (void)loadSongs {
    [MGSongStore.shared list:^(NSArray<NSDictionary *> *songs, NSError *error){
        if (error) return;
        NSMutableDictionary *titles=[NSMutableDictionary dictionary];
        for (NSDictionary *song in songs) {
            if (!song[@"captureKey"] || ![[MGSongStore.shared audioURL:song] checkResourceIsReachableAndReturnError:NULL]) continue;
            NSString *title=MGFold(song[@"captureTitle"] ?: song[@"title"]);
            if (!titles[title]) titles[title]=[NSMutableArray array];
            [titles[title] addObject:song];
        }
        self.titles=titles; [self refreshVisible];
    }];
}
- (instancetype)init {
    if ((self=[super init])) {
        _cells=[NSHashTable weakObjectsHashTable];
        for (NSString *name in @[@"MGCapturedSongSaved",@"MGSongLibraryEdited",UIApplicationDidBecomeActiveNotification])
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(changed:) name:name object:nil];
        _monitor=nw_path_monitor_create(); nw_path_monitor_set_queue(_monitor,dispatch_get_main_queue());
        nw_path_monitor_set_update_handler(_monitor,^(nw_path_t path){
            BOOL offline=nw_path_get_status(path)!=nw_path_status_satisfied;
            if (self.offline!=offline) { self.offline=offline; [self refreshVisible]; }
        }); nw_path_monitor_start(_monitor); [self loadSongs];
    } return self;
}
- (void)changed:(NSNotification *)note { (void)note; [self loadSongs]; }
@end

static NSArray<NSDictionary *> *MGVisibleSavedSongs(UIView *cell, NSDictionary *start, BOOL entireWindow) {
    UIView *list=cell.superview;
    while (list && ![list isKindOfClass:UITableView.class] && ![list isKindOfClass:UICollectionView.class]) list=list.superview;
    NSArray *visible=[list isKindOfClass:UITableView.class] ? ((UITableView *)list).visibleCells :
        [list isKindOfClass:UICollectionView.class] ? ((UICollectionView *)list).visibleCells : @[];
    visible=[visible sortedArrayUsingComparator:^NSComparisonResult(UIView *a,UIView *b){
        CGFloat y1=CGRectGetMinY([a convertRect:a.bounds toView:list]),y2=CGRectGetMinY([b convertRect:b.bounds toView:list]);
        if (y1==y2) return NSOrderedSame;
        return y1<y2 ? NSOrderedAscending : NSOrderedDescending;
    }];
    if (!start) return @[];
    NSMutableArray *songs=entireWindow ? [NSMutableArray array] : [NSMutableArray arrayWithObject:start];
    BOOL after=entireWindow;
    for (UIView *row in visible) {
        if (row==cell) { after=YES; if (!entireWindow) continue; }
        MGOfflineRowButton *overlay=objc_getAssociatedObject(row,&MGRowKey);
        if (after && overlay.song && ![songs containsObject:overlay.song]) [songs addObject:overlay.song];
    }
    return songs.count ? songs : @[start];
}

void MGClearOfflineRow(UIView *cell) {
    [objc_getAssociatedObject(cell,&MGRowKey) removeFromSuperview];
    objc_setAssociatedObject(cell,&MGRowKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
void MGUpdateOfflineRow(UIView *cell) {
    if (!cell.window) { MGClearOfflineRow(cell); return; }
    MGOfflineRowIndex *index=MGOfflineRowIndex.shared;
    [index.cells addObject:cell];
    if (!index.offline || !index.titles.count || cell.window.rootViewController.presentedViewController ||
        cell.bounds.size.width < cell.window.bounds.size.width*0.65 || cell.bounds.size.height>135) {
        MGClearOfflineRow(cell); return;
    }
    MGOfflineRowButton *button=objc_getAssociatedObject(cell,&MGRowKey);
    NSMutableArray *labels=[NSMutableArray array];
    NSMutableArray<UIView *> *queue=[cell.subviews mutableCopy];
    for (NSUInteger i=0;i<queue.count && i<96;i++) {
        UIView *v=queue[i];
        if (v==button || v.hidden || v.alpha<=0) continue;
        if ([v isKindOfClass:UILabel.class] && ((UILabel *)v).text.length) [labels addObject:v];
        else if (queue.count<96) [queue addObjectsFromArray:v.subviews];
    }
    UILabel *title=nil,*artist=nil;
    NSDictionary *match=nil;
    for (UILabel *label in labels) {
        for (NSDictionary *song in index.titles[MGFold(label.text)]) {
            NSString *wanted=MGFold(song[@"captureArtist"] ?: song[@"artist"]);
            if (!wanted.length) continue;
            for (UILabel *sub in labels) {
                if (sub==label) continue;
                NSString *value=MGFold(sub.text);
                if (![value isEqual:wanted] && ![value hasSuffix:[@" • " stringByAppendingString:wanted]] &&
                    ![value hasSuffix:[@" · " stringByAppendingString:wanted]]) continue;
                if (match && ![match[@"id"] isEqual:song[@"id"]]) { MGClearOfflineRow(cell); return; }
                match=song; title=label; artist=sub;
            }
        }
    }
    if (!match) { MGClearOfflineRow(cell); return; }
    if (!button) {
        button=[[MGOfflineRowButton alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(cell,&MGRowKey,button,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [cell addSubview:button];
    }
    // Leave the native trailing options control available.
    CGRect bounds=cell.bounds; bounds.size.width=MAX(0,bounds.size.width-48);
    if (cell.effectiveUserInterfaceLayoutDirection==UIUserInterfaceLayoutDirectionRightToLeft) bounds.origin.x+=48;
    button.frame=bounds; button.song=match;
    button.accessibilityLabel=[NSString stringWithFormat:@"%@, %@, saved on this iPhone",title.text,artist.text];
    button.accessibilityHint=@"Play or pause the local copy";
    NSArray *sources=@[title,artist], *copies=@[button.nameLabel,button.artistLabel];
    for (NSUInteger i=0;i<sources.count;i++) {
        UILabel *source=sources[i],*copy=copies[i];
        copy.frame=[source convertRect:source.bounds toView:button]; copy.font=source.font;
        copy.textAlignment=source.textAlignment; copy.lineBreakMode=source.lineBreakMode;
        copy.text=source.text; copy.textColor=i ? UIColor.lightGrayColor : UIColor.whiteColor;
    }
    if (cell.subviews.lastObject!=button) [cell bringSubviewToFront:button];
}
