#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "MangaViewController.h"
#import "MGGlass.h"
#import "MGSettings.h"
#import "MGOfflineRows.h"
#import "MGSongPlayer.h"
#import "MGMusicViewController.h"
#import "MGSongStore.h"
#import "MGStreamEffects.h"
#import <objc/message.h>
#include <math.h>

@interface MGDockButton : UIButton
@property(nonatomic,strong) UIImageView *glyph;
@property(nonatomic,strong) UILabel *caption;
@property(nonatomic,strong) UIView *highlight;
@end

@implementation MGDockButton
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        _highlight=[UIView new]; _highlight.userInteractionEnabled=NO;
        _highlight.layer.cornerCurve=kCACornerCurveContinuous;
        _glyph=[UIImageView new]; _glyph.contentMode=UIViewContentModeScaleAspectFit;
        _caption=[UILabel new]; _caption.textAlignment=NSTextAlignmentCenter;
        _caption.font=[UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
        _caption.adjustsFontSizeToFitWidth=YES;
        _caption.minimumScaleFactor=.78;
        _glyph.userInteractionEnabled=NO; _caption.userInteractionEnabled=NO;
        [self addSubview:_highlight]; [self addSubview:_glyph]; [self addSubview:_caption];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds=self.bounds;
    CGFloat h=CGRectGetHeight(bounds), w=CGRectGetWidth(bounds);
    self.highlight.frame=CGRectInset(bounds,2,2);
    self.highlight.layer.cornerRadius=CGRectGetHeight(self.highlight.bounds)/2;
    CGFloat iconSize=h>=56 ? 22 : 20;
    CGFloat topPad=MAX(5,(h-iconSize-14)/2);
    self.glyph.frame=CGRectMake((w-iconSize)/2,topPad,iconSize,iconSize);
    self.caption.frame=CGRectMake(2,CGRectGetMaxY(self.glyph.frame)+2,MAX(0,w-4),13);
}
@end

@interface MGMiniArtworkView : UIView
@end
@implementation MGMiniArtworkView {
    CAGradientLayer *_gradient;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.layer.cornerRadius=10;
        self.layer.cornerCurve=kCACornerCurveContinuous;
        self.clipsToBounds=YES;
        self.userInteractionEnabled=NO;
        _gradient=[CAGradientLayer layer];
        _gradient.startPoint=CGPointMake(0,0);
        _gradient.endPoint=CGPointMake(1,1);
        [self.layer addSublayer:_gradient];
        UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightSemibold];
        UIImageView *note=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"music.note" withConfiguration:cfg]];
        note.tintColor=UIColor.whiteColor;
        note.translatesAutoresizingMaskIntoConstraints=NO;
        [self addSubview:note];
        [NSLayoutConstraint activateConstraints:@[
            [note.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [note.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
        [self refreshColors];
    }
    return self;
}
- (void)refreshColors {
    UIColor *accent=MGAccentColor();
    _gradient.colors=@[(id)[accent colorWithAlphaComponent:0.95].CGColor,(id)[accent colorWithAlphaComponent:0.45].CGColor];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _gradient.frame=self.bounds;
}
@end

@interface MGDockHostView : UIView
@end
@implementation MGDockHostView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:point withEvent:event];
    return hit==self ? nil : hit;
}
@end

@interface MGSystemTabBar : UITabBar
@property (nonatomic) CGFloat platterSideMargin;
@end
@implementation MGSystemTabBar
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat m=self.platterSideMargin;
    if (m>0 && (point.x<m || point.x>CGRectGetWidth(self.bounds)-m)) return nil;
    return [super hitTest:point withEvent:event];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    NSMutableArray<UIView *> *q=[self.subviews mutableCopy];
    for (NSUInteger i=0; i<q.count && i<64; i++) {
        UIView *v=q[i];
        if ([v isKindOfClass:UILabel.class]) {
            UILabel *lbl=(UILabel *)v;
            if (!lbl.adjustsFontSizeToFitWidth) {
                lbl.adjustsFontSizeToFitWidth=YES;
                lbl.minimumScaleFactor=0.78;
            }
        }
        if (q.count<64) [q addObjectsFromArray:v.subviews];
    }
}
@end

@interface MGDockContainerView : UIVisualEffectView
@end
@implementation MGDockContainerView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit=[super hitTest:point withEvent:event];
    return (hit==self || hit==self.contentView) ? nil : hit;
}
@end

@interface MGDockEntry : NSObject
@property (nonatomic, weak) UIControl *control;
@property (nonatomic, weak) UITabBarController *controller;
@property (nonatomic, weak) UITabBarItem *originalItem;
@property (nonatomic) NSUInteger originalIndex;
@property (nonatomic, copy) NSString *title, *role;
@property (nonatomic, strong) UIImage *image, *selectedImage;
@end
@implementation MGDockEntry
@end
#ifndef MG_BUILD_SHA
#define MG_BUILD_SHA local
#endif
#define MG_STRINGIFY_RAW(x) #x
#define MG_STRINGIFY(x) MG_STRINGIFY_RAW(x)
static char MGDockCoordinatorKey, MGHomeFooterKey, MGConcealedDockKey, MGTrackMenuBarKey;
NSString *MGInstalledBuildDisplay(void) { return @"MangaGlass 3.9.1 · " @MG_STRINGIFY(MG_BUILD_SHA); }

static void MGPlaceVersionFooter(UIScrollView *scroll) {
    UILabel *label=objc_getAssociatedObject(scroll,&MGHomeFooterKey);
    if (!label || !scroll.contentSize.height) return;
    CGFloat y=MAX(scroll.contentSize.height,scroll.bounds.size.height-scroll.adjustedContentInset.bottom-28);
    label.frame=CGRectMake(8,y,MAX(0,scroll.bounds.size.width-16),28);
    label.backgroundColor=MGHasCustomBackground() ? UIColor.clearColor : MGBackgroundColor();
}
static void MGMountVersionFooter(UIViewController *controller) {
    NSString *name=NSStringFromClass(controller.class).lowercaseString;
    BOOL home=[name hasPrefix:@"spthome"] || [name containsString:@"home_funkispageimpl"] || [name containsString:@"home_evopageimpl"] || ([name containsString:@"home"] && [name containsString:@"pageimpl"]);
    if (!home || !controller.isViewLoaded || !controller.view.window) return;
    NSMutableArray<UIView *> *views=[NSMutableArray arrayWithObject:controller.view];
    UIScrollView *best=nil;
    CGFloat area=0;
    for (NSUInteger i=0;i<views.count && i<160;i++) {
        UIView *v=views[i];
        if (v.isHidden) continue;
        if ([v isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll=(UIScrollView *)v;
            CGFloat candidate=scroll.bounds.size.width*scroll.bounds.size.height;
            if (scroll.bounds.size.height>260 && candidate>area) { area=candidate; best=scroll; }
        }
        [views addObjectsFromArray:v.subviews];
    }
    if (!best || objc_getAssociatedObject(best,&MGHomeFooterKey)) return;
    UILabel *label=[UILabel new];
    label.text=MGInstalledBuildDisplay();
    label.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]; label.textColor=UIColor.secondaryLabelColor;
    label.backgroundColor=MGHasCustomBackground() ? UIColor.clearColor : MGBackgroundColor(); label.textAlignment=NSTextAlignmentCenter;
    objc_setAssociatedObject(best,&MGHomeFooterKey,label,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIEdgeInsets inset=best.contentInset; inset.bottom+=32; best.contentInset=inset;
    [best addSubview:label]; MGPlaceVersionFooter(best);
}
static BOOL MGSpotifyWindow(UIWindow *window) {
    if (!window.rootViewController) return NO;
    NSMutableArray *queue=[NSMutableArray arrayWithObject:window.rootViewController];
    for (NSUInteger i=0; i<queue.count && i<32; i++) {
        UIViewController *controller=queue[i]; NSString *name=NSStringFromClass(controller.class);
        NSBundle *bundle=[NSBundle bundleForClass:controller.class];
        if ([name hasPrefix:@"SPT"] || [bundle.bundleIdentifier.lowercaseString containsString:@"spotify"] || bundle==NSBundle.mainBundle) return YES;
        if (queue.count<32) [queue addObjectsFromArray:controller.childViewControllers];
    }
    return NO;
}
@interface MGDockCoordinator : NSObject <UITabBarDelegate>
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, weak) UIView *dock;
@property (nonatomic, weak) UIView *concealedDock;
@property (nonatomic, strong) NSMutableArray<UIView *> *concealedScrims;
@property (nonatomic) float dockOpacity;
@property (nonatomic) CGFloat dockAlpha;
@property (nonatomic) BOOL dockHidden, dockAccessibilityHidden, dockInteractionEnabled;
@property (nonatomic, strong) MGDockHostView *dockHost;
@property (nonatomic, strong) MGSystemTabBar *mainTabBar, *searchTabBar;
@property (nonatomic) BOOL nativeBarMode, nativeBarNeedsRebuild, nativeBarRevealedInactive;
@property (nonatomic, strong) MGDockContainerView *dockContainer;
@property (nonatomic, strong) UIVisualEffectView *cover, *searchSurface, *playerSurface, *popup;
@property (nonatomic, strong) UIView *lensView;
@property (nonatomic) BOOL nativeLens, lensDragging, lensPositioned;
@property (nonatomic) NSInteger lensHoveredTabIndex, lastSelectedTabIndex;
@property (nonatomic) CGPoint lensLastDragPoint;
@property (nonatomic) CFTimeInterval lensLastDragTime;
@property (nonatomic, strong) UILongPressGestureRecognizer *dockGesture;
@property (nonatomic, strong) UISelectionFeedbackGenerator *haptics;
@property (nonatomic, strong) UIButton *searchButton;
@property (nonatomic, strong) UIView *searchHighlight;
@property (nonatomic, strong) UIControl *menuShield;
@property (nonatomic, weak) UIButton *menuAnchor;
@property (nonatomic) CGRect menuAnchorRect;
@property (nonatomic, strong) UIStackView *tabs;
@property (nonatomic, copy) NSArray<MGDockButton *> *tabButtons;
@property (nonatomic, copy) NSArray<MGDockEntry *> *entries;
@property (nonatomic) NSUInteger searchEntryIndex;
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) UIControl *playerTapArea;
@property (nonatomic, strong) MGMiniArtworkView *playerArtwork;
@property (nonatomic, strong) UIButton *pauseButton, *nextButton;
@property (nonatomic, strong) UILabel *trackName, *artistName;
@property (nonatomic, strong) UIView *playerProgressTrack, *playerProgressFill;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic) BOOL queued, refreshing, appearanceDirty;
@property (nonatomic) CGFloat styledHeight;
@property (nonatomic) CGPoint floatingCenter;
@property (nonatomic, weak) UIControl *lastActivated;
- (void)refresh;
- (void)schedule;
@end
static NSString *MGDockLabel(UIView *view) {
    NSMutableArray *words=[NSMutableArray array];
    if (view.accessibilityLabel.length) [words addObject:view.accessibilityLabel];
    if (view.accessibilityIdentifier.length) [words addObject:view.accessibilityIdentifier];
    NSMutableArray *queue=[NSMutableArray arrayWithObject:view];
    for (NSUInteger i=0; i<queue.count && i<24; i++) {
        UIView *child=queue[i];
        if ([child isKindOfClass:[UILabel class]] && ((UILabel *)child).text.length) [words addObject:((UILabel *)child).text];
        if ([child isKindOfClass:[UIButton class]] && ((UIButton *)child).currentTitle.length) [words addObject:((UIButton *)child).currentTitle];
        if (queue.count<24) [queue addObjectsFromArray:child.subviews];
    }
    return [words componentsJoinedByString:@" "].lowercaseString;
}
static NSString *MGDockRole(NSString *label) {
    if ([label containsString:@"create"]) return @"create";
    if ([label containsString:@"library"]) return @"library";
    if ([label containsString:@"search"]) return @"search";
    if ([label containsString:@"home"]) return @"home";
    return nil;
}
static NSString *MGDockTitle(NSString *role) { return @{@"home":@"Home",@"search":@"Search",@"library":@"Library",@"create":@"M&S"}[role]; }
static UIImage *MGDockIconForRoleState(NSString *role, BOOL selected) {
    NSString *name=@"circle.fill";
    if ([role isEqualToString:@"home"]) name=selected ? @"house.fill" : @"house";
    else if ([role isEqualToString:@"library"]) name=selected ? @"books.vertical.fill" : @"books.vertical";
    else if ([role isEqualToString:@"create"]) name=selected ? @"square.grid.2x2.fill" : @"square.grid.2x2";
    else if ([role isEqualToString:@"search"]) name=@"magnifyingglass";
    return [[UIImage systemImageNamed:name] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
static UIImage *MGDockIconForRole(NSString *role) {
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightSemibold];
    NSString *name=@"circle.fill";
    if ([role isEqualToString:@"home"]) name=@"house.fill";
    else if ([role isEqualToString:@"library"]) name=@"books.vertical.fill";
    else if ([role isEqualToString:@"create"]) name=@"square.grid.2x2.fill";
    else if ([role isEqualToString:@"search"]) name=@"magnifyingglass";
    return [[UIImage systemImageNamed:name withConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}
static UIView *MGFindDock(UIWindow *window, UIView *concealedDock) {
    NSMutableArray<UIView *> *queue=[window.subviews mutableCopy];
    for (NSUInteger i=0; i<queue.count && i<400; i++) {
        UIView *view=queue[i];
        if ([view.accessibilityIdentifier hasPrefix:@"mg."]) continue;
        if (view!=concealedDock && (view.hidden || view.alpha<.01)) continue;
        NSString *name=NSStringFromClass(view.class).lowercaseString;
        BOOL candidate=[view isKindOfClass:[UITabBar class]] || [name containsString:@"tabbar"] || [name containsString:@"bottomnavigation"];
        if (candidate) {
            CGRect rect=[view convertRect:view.bounds toView:window];
            if (rect.size.width>window.bounds.size.width*.6 && rect.size.height>=32 && rect.size.height<=160 && CGRectGetMinY(rect)>=window.bounds.size.height*.65 && CGRectGetMinY(rect)<window.bounds.size.height) return view;
        }
        if (![view isKindOfClass:[UIVisualEffectView class]] && ![view isKindOfClass:[UIImageView class]] && queue.count<500) [queue addObjectsFromArray:view.subviews];
    }
    return nil;
}
static UITabBarController *MGTabController(UIViewController *root, UITabBar *bar) {
    if (!root) return nil;
    NSMutableArray *queue=[NSMutableArray arrayWithObject:root];
    for (NSUInteger i=0; i<queue.count && i<80; i++) {
        UIViewController *controller=queue[i];
        if (controller.isViewLoaded && [controller isKindOfClass:[UITabBarController class]] && ((UITabBarController *)controller).tabBar==bar) return (id)controller;
        if (queue.count<80) [queue addObjectsFromArray:controller.childViewControllers];
    }
    return nil;
}
static NSArray<MGDockEntry *> *MGDockEntries(UIView *dock, UIWindow *window) {
    NSMutableArray *result=[NSMutableArray array];
    if ([dock isKindOfClass:[UITabBar class]]) {
        UITabBar *native=(id)dock; UITabBarController *controller=MGTabController(window.rootViewController,native);
        if (controller && native.items.count==controller.viewControllers.count && native.items.count<=5) {
            for (NSUInteger i=0; i<native.items.count; i++) {
                UITabBarItem *item=native.items[i]; NSString *role=MGDockRole([NSString stringWithFormat:@"%@ %@ %@",item.title ?: @"",item.accessibilityLabel ?: @"",item.accessibilityIdentifier ?: @""].lowercaseString);
                if (!role) return @[];
                MGDockEntry *entry=[MGDockEntry new]; entry.controller=controller; entry.originalItem=item; entry.originalIndex=i; entry.role=role; entry.title=MGDockTitle(role) ?: item.title;
                entry.image=MGDockIconForRole(role); entry.selectedImage=entry.image; [result addObject:entry];
            }
            return result;
        }
    }
    NSMutableArray<UIView *> *queue=[dock.subviews mutableCopy];
    for (NSUInteger i=0; i<queue.count && i<160; i++) {
        UIView *view=queue[i]; if (view.hidden || view.alpha<.01) continue;
        if ([view isKindOfClass:[UIControl class]]) {
            UIControl *control=(id)view;
            NSString *label=MGDockLabel(view);
            if (!MGDockRole(label) && view.superview.bounds.size.width<dock.bounds.size.width*.45) label=MGDockLabel(view.superview);
            NSString *role=MGDockRole(label);
            UIControlEvents events=control.allControlEvents;
            if (role && control.allTargets.count && (events & (UIControlEventTouchUpInside|UIControlEventPrimaryActionTriggered))) {
                CGRect rect=[view convertRect:view.bounds toView:window];
                if (rect.size.width>=24 && rect.size.height>=24 && CGRectGetMidY(rect)>window.bounds.size.height*.75) {
                    MGDockEntry *entry=[MGDockEntry new]; entry.control=control; entry.role=role; entry.title=MGDockTitle(role); entry.image=MGDockIconForRole(role); entry.selectedImage=entry.image; [result addObject:entry]; continue;
                }
            }
        }
        if (![view isKindOfClass:[UIImageView class]] && ![view isKindOfClass:[UIVisualEffectView class]] && queue.count<160) [queue addObjectsFromArray:view.subviews];
    }
    [result sortUsingComparator:^NSComparisonResult(MGDockEntry *a, MGDockEntry *b) {
        CGFloat x=[a.control convertRect:a.control.bounds toView:window].origin.x, y=[b.control convertRect:b.control.bounds toView:window].origin.x;
        return x<y ? NSOrderedAscending : x>y ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableSet *roles=[NSMutableSet set]; CGFloat firstY=0;
    for (MGDockEntry *entry in result) {
        if ([roles containsObject:entry.role]) return @[];
        [roles addObject:entry.role]; CGFloat y=CGRectGetMidY([entry.control convertRect:entry.control.bounds toView:window]);
        if (firstY && fabs(y-firstY)>20) return @[]; firstY=y;
    }
    return result;
}
@implementation MGDockCoordinator
- (instancetype)init {
    if ((self=[super init])) {
        self.appearanceDirty=YES;
        self.searchEntryIndex=NSNotFound;
        self.lastSelectedTabIndex=-1;
        self.lensHoveredTabIndex=-1;
        self.concealedScrims=[NSMutableArray array];
        self.haptics=[UISelectionFeedbackGenerator new];
        for (NSString *name in @[MGSettingsDidChangeNotification,UIAccessibilityReduceTransparencyStatusDidChangeNotification,NSProcessInfoPowerStateDidChangeNotification,UIDeviceOrientationDidChangeNotification,UIApplicationDidBecomeActiveNotification,UIApplicationWillResignActiveNotification,UIApplicationDidEnterBackgroundNotification,MGSongPlaybackChanged]) [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed:) name:name object:nil];
    } return self;
}
- (void)dealloc { [self.progressTimer invalidate]; [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)changed:(NSNotification *)notification {
    if (!NSThread.isMainThread) {
        __weak typeof(self) weakSelf=self;
        dispatch_async(dispatch_get_main_queue(),^{ [weakSelf changed:notification]; });
        return;
    }
    if ([notification.name isEqual:UIApplicationDidEnterBackgroundNotification]) {
        [self hideCustomDock];
        return;
    }
    if ([notification.name isEqual:UIApplicationDidBecomeActiveNotification] && self.nativeBarRevealedInactive) {
        self.nativeBarRevealedInactive=NO;
        self.nativeBarNeedsRebuild=YES;
    }
    if (MGIsAppearancePreference(notification.userInfo[@"key"]) ||
        [notification.name isEqual:UIAccessibilityReduceTransparencyStatusDidChangeNotification] ||
        [notification.name isEqual:NSProcessInfoPowerStateDidChangeNotification]) {
        self.appearanceDirty=YES;
        self.nativeBarNeedsRebuild=YES;
        self.styledHeight=0;
        if (self.playerSurface) MGStyleGlassSurface(self.playerSurface,CGRectGetHeight(self.playerSurface.bounds)/2 ?: 29,YES,YES);
        if (self.popup) MGStyleGlassSurface(self.popup,22,NO,NO);
        [self.playerArtwork refreshColors];
    }
    [self schedule];
}
- (void)schedule {
    if (!NSThread.isMainThread) { __weak typeof(self) weakSelf=self; dispatch_async(dispatch_get_main_queue(),^{ [weakSelf schedule]; }); return; }
    if (self.queued || self.refreshing) return; self.queued=YES; __weak typeof(self) weakSelf=self;
    dispatch_async(dispatch_get_main_queue(),^{ typeof(self) owner=weakSelf; if (!owner) return; owner.queued=NO; [owner refresh]; });
}
- (void)refresh {
    if (self.refreshing || !NSThread.isMainThread) return;
    self.refreshing=YES; [self updateDock]; self.refreshing=NO;
}
- (BOOL)matchesEntries:(NSArray<MGDockEntry *> *)entries {
    if (entries.count!=self.entries.count) return NO;
    for (NSUInteger i=0; i<entries.count; i++) {
        MGDockEntry *a=entries[i], *b=self.entries[i];
        if (a.control!=b.control || a.controller!=b.controller || a.originalItem!=b.originalItem || a.originalIndex!=b.originalIndex || ![a.title isEqualToString:b.title] || ![a.role isEqualToString:b.role]) return NO;
    }
    return YES;
}
static BOOL MGContainsControl(UIView *root) {
    NSMutableArray<UIView *> *q=[NSMutableArray arrayWithObject:root];
    for (NSUInteger i=0; i<q.count && i<24; i++) {
        UIView *v=q[i];
        if ([v isKindOfClass:UIControl.class]) return YES;
        if (q.count<24) [q addObjectsFromArray:v.subviews];
    }
    return NO;
}
- (void)restoreNativeDock {
    for (UIView *scrim in self.concealedScrims) {
        scrim.hidden=NO;
        scrim.alpha=1.0;
    }
    [self.concealedScrims removeAllObjects];
    UIView *dock=self.concealedDock;
    if (!dock) return;
    objc_setAssociatedObject(dock,&MGConcealedDockKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dock.hidden=self.dockHidden;
    dock.alpha=self.dockAlpha;
    dock.layer.opacity=self.dockOpacity;
    dock.accessibilityElementsHidden=self.dockAccessibilityHidden;
    dock.userInteractionEnabled=self.dockInteractionEnabled;
    self.concealedDock=nil;
}
- (void)concealNativeDock:(UIView *)dock {
    if (self.concealedDock!=dock) {
        [self restoreNativeDock];
        self.concealedDock=dock;
        self.dockHidden=dock.hidden;
        self.dockAlpha=dock.alpha;
        self.dockOpacity=dock.layer.opacity;
        self.dockAccessibilityHidden=dock.accessibilityElementsHidden;
        self.dockInteractionEnabled=dock.userInteractionEnabled;
    }
    objc_setAssociatedObject(dock,&MGConcealedDockKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    dock.hidden=YES;
    dock.alpha=0;
    dock.layer.opacity=0;
    dock.accessibilityElementsHidden=YES;
    dock.userInteractionEnabled=NO;

    // Conceal Spotify's dark bottom fade scrim sitting right behind the native tab bar
    // so colorful artwork & custom wallpaper refract brightly through our Liquid Glass dock.
    UIView *parent=dock.superview;
    if (parent && parent!=self.window) {
        CGRect winBounds=self.window.bounds;
        for (UIView *sibling in parent.subviews) {
            if (sibling==dock || sibling.hidden || sibling.alpha<0.01) continue;
            if ([sibling.accessibilityIdentifier hasPrefix:@"mg."]) continue;
            NSString *lower=NSStringFromClass(sibling.class).lowercaseString;
            if ([lower containsString:@"nowplayingbar"] || [lower containsString:@"miniplayer"] || [lower containsString:@"playerbar"]) continue;
            CGRect r=[sibling convertRect:sibling.bounds toView:self.window];
            if (r.size.width>=winBounds.size.width*0.65 && r.size.height>=24 && r.size.height<=190 &&
                CGRectGetMinY(r)>=winBounds.size.height*0.72 && !MGContainsControl(sibling)) {
                sibling.hidden=YES;
                sibling.alpha=0;
                if (![self.concealedScrims containsObject:sibling]) [self.concealedScrims addObject:sibling];
            }
        }
    }
}
- (void)rebuildLiquidLens {
    [self.lensView removeFromSuperview];
    BOOL native=NO;
    UIColor *restColor=[MGTextColor() colorWithAlphaComponent:0.16];
    self.lensView=MGCreateLiquidLensView(self.cover.contentView,restColor,&native);
    self.nativeLens=native;
    self.lensView.accessibilityIdentifier=@"mg.dockLens";
    self.lensView.layer.zPosition=0;
    self.tabs.layer.zPosition=1;
    self.lensPositioned=NO;
    [self.cover.contentView insertSubview:self.lensView belowSubview:self.tabs];
}
- (CGRect)restingLensRectForButton:(MGDockButton *)button {
    CGRect r=[button convertRect:button.bounds toView:self.cover.contentView];
    return CGRectInset(r,2,2);
}
- (CGRect)liftedLensRectForButton:(MGDockButton *)button {
    CGRect r=[self restingLensRectForButton:button];
    return CGRectInset(r,-5,-3);
}
- (MGDockButton *)dockButtonAtPoint:(CGPoint)point {
    MGDockButton *best=nil;
    CGFloat bestDist=CGFLOAT_MAX;
    for (MGDockButton *btn in self.tabButtons) {
        CGRect r=[btn convertRect:btn.bounds toView:self.cover.contentView];
        if (CGRectGetMinX(r)<=point.x && point.x<=CGRectGetMaxX(r)) return btn;
        CGFloat d=fabs(CGRectGetMidX(r)-point.x);
        if (d<bestDist) { bestDist=d; best=btn; }
    }
    return best;
}
- (void)applyLensRestFrame:(CGRect)rect animated:(BOOL)animated briefLift:(BOOL)briefLift {
    if (!self.lensView || CGRectIsEmpty(rect)) return;
    BOOL canAnimate=animated && !UIAccessibilityIsReduceMotionEnabled() && !NSProcessInfo.processInfo.isLowPowerModeEnabled;
    if (!canAnimate) {
        self.lensView.transform=CGAffineTransformIdentity;
        self.lensView.bounds=CGRectMake(0,0,rect.size.width,rect.size.height);
        self.lensView.center=CGPointMake(CGRectGetMidX(rect),CGRectGetMidY(rect));
        if (!self.nativeLens) self.lensView.layer.cornerRadius=rect.size.height/2;
        self.lensView.layer.zPosition=0;
        MGSetLiquidLensLifted(self.lensView,self.nativeLens,NO,NO,nil);
        self.lensPositioned=YES;
        return;
    }
    CGPoint targetCenter=CGPointMake(CGRectGetMidX(rect),CGRectGetMidY(rect));
    if (briefLift) {
        CGFloat dx=targetCenter.x-self.lensView.center.x;
        CGFloat stretchX=1.0+MIN(0.10,fabs(dx)/260.0);
        CGFloat stretchY=1.0/sqrt(stretchX);
        self.lensView.layer.zPosition=self.nativeLens ? 2 : 0;
        CGRect liftedRect=CGRectInset(rect,-4,-2);
        MGSetLiquidLensLifted(self.lensView,self.nativeLens,YES,YES,^{
            self.lensView.bounds=CGRectMake(0,0,liftedRect.size.width,liftedRect.size.height);
            if (!self.nativeLens) self.lensView.layer.cornerRadius=liftedRect.size.height/2;
        });
        [UIView animateWithDuration:0.34 delay:0 usingSpringWithDamping:0.68 initialSpringVelocity:0.35 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
            self.lensView.center=targetCenter;
            self.lensView.transform=CGAffineTransformMakeScale(stretchX,stretchY);
        } completion:nil];
        __weak typeof(self) weakSelf=self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.16*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            typeof(self) owner=weakSelf;
            if (!owner || owner.lensDragging) return;
            MGSetLiquidLensLifted(owner.lensView,owner.nativeLens,NO,YES,^{
                owner.lensView.bounds=CGRectMake(0,0,rect.size.width,rect.size.height);
                if (!owner.nativeLens) owner.lensView.layer.cornerRadius=rect.size.height/2;
            });
            [UIView animateWithDuration:0.30 delay:0 usingSpringWithDamping:0.74 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
                owner.lensView.transform=CGAffineTransformIdentity;
            } completion:^(__unused BOOL finished){
                if (!owner.lensDragging) owner.lensView.layer.zPosition=0;
            }];
        });
    } else {
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.2 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
            self.lensView.transform=CGAffineTransformIdentity;
            self.lensView.bounds=CGRectMake(0,0,rect.size.width,rect.size.height);
            self.lensView.center=targetCenter;
            if (!self.nativeLens) self.lensView.layer.cornerRadius=rect.size.height/2;
        } completion:nil];
        self.lensView.layer.zPosition=0;
    }
    self.lensPositioned=YES;
}
- (void)applyTabVisualsWithActiveTag:(NSInteger)activeTag {
    for (MGDockButton *button in self.tabButtons) {
        NSUInteger idx=(NSUInteger)button.tag;
        if (idx>=self.entries.count) continue;
        BOOL active=(NSInteger)idx==activeTag;
        UIColor *color=active ? MGAccentColor() : [MGTextColor() colorWithAlphaComponent:.90];
        button.glyph.tintColor=color;
        button.caption.textColor=color;
        button.highlight.backgroundColor=UIColor.clearColor;
    }
}
- (void)handleDockGesture:(UILongPressGestureRecognizer *)gesture {
    if (!self.tabButtons.count || !self.lensView) return;
    CGPoint pt=[gesture locationInView:self.cover.contentView];
    CGFloat midY=CGRectGetMidY(self.cover.bounds);
    BOOL lowPower=NSProcessInfo.processInfo.isLowPowerModeEnabled || UIAccessibilityIsReduceMotionEnabled();
    MGDockButton *hovered=[self dockButtonAtPoint:pt];
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan: {
            self.lensDragging=YES;
            self.lensLastDragPoint=pt;
            self.lensLastDragTime=CACurrentMediaTime();
            self.lensHoveredTabIndex=hovered ? hovered.tag : -1;
            [self.haptics prepare];
            if (hovered) {
                CGRect liftedRect=lowPower ? [self restingLensRectForButton:hovered] : [self liftedLensRectForButton:hovered];
                self.lensView.alpha=1.0;
                if (!lowPower) self.lensView.layer.zPosition=self.nativeLens ? 2 : 0;
                MGSetLiquidLensLifted(self.lensView,self.nativeLens,!lowPower,!lowPower,^{
                    self.lensView.bounds=CGRectMake(0,0,liftedRect.size.width,liftedRect.size.height);
                    if (!self.nativeLens) self.lensView.layer.cornerRadius=liftedRect.size.height/2;
                });
                [UIView animateWithDuration:lowPower ? 0.0 : 0.24 delay:0 usingSpringWithDamping:0.70 initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
                    self.lensView.center=CGPointMake(CGRectGetMidX(liftedRect),midY);
                    self.lensView.transform=CGAffineTransformIdentity;
                } completion:nil];
                [self applyTabVisualsWithActiveTag:hovered.tag];
            }
            break;
        }
        case UIGestureRecognizerStateChanged: {
            if (!self.lensDragging) break;
            CFTimeInterval now=CACurrentMediaTime();
            CFTimeInterval dt=MAX(0.008,now-self.lensLastDragTime);
            CGFloat vx=(pt.x-self.lensLastDragPoint.x)/(CGFloat)dt;
            self.lensLastDragPoint=pt;
            self.lensLastDragTime=now;

            CGFloat halfW=CGRectGetWidth(self.lensView.bounds)/2;
            CGFloat minX=halfW+2, maxX=MAX(minX,CGRectGetWidth(self.cover.bounds)-halfW-2);
            CGFloat clampedX=MIN(maxX,MAX(minX,pt.x));
            CGFloat stretchX=lowPower ? 1.0 : (1.0+MIN(0.09,fabs(vx)/2600.0));
            CGFloat stretchY=lowPower ? 1.0 : (1.0/sqrt(stretchX));
            [UIView animateWithDuration:0.08 delay:0 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction|UIViewAnimationOptionCurveEaseOut animations:^{
                self.lensView.center=CGPointMake(clampedX,midY);
                self.lensView.transform=CGAffineTransformMakeScale(stretchX,stretchY);
            } completion:nil];

            if (hovered && hovered.tag!=self.lensHoveredTabIndex) {
                self.lensHoveredTabIndex=hovered.tag;
                [self.haptics selectionChanged];
                [self applyTabVisualsWithActiveTag:hovered.tag];
            }
            break;
        }
        case UIGestureRecognizerStateEnded: {
            self.lensDragging=NO;
            BOOL validDrop=(hovered && fabs(pt.y-midY)<95);
            MGDockButton *target=validDrop ? hovered : nil;
            if (target) {
                CGRect restRect=[self restingLensRectForButton:target];
                MGSetLiquidLensLifted(self.lensView,self.nativeLens,NO,!lowPower,^{
                    self.lensView.bounds=CGRectMake(0,0,restRect.size.width,restRect.size.height);
                    if (!self.nativeLens) self.lensView.layer.cornerRadius=restRect.size.height/2;
                });
                [UIView animateWithDuration:lowPower ? 0.0 : 0.34 delay:0 usingSpringWithDamping:0.68 initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
                    self.lensView.center=CGPointMake(CGRectGetMidX(restRect),CGRectGetMidY(restRect));
                    self.lensView.transform=CGAffineTransformIdentity;
                } completion:^(__unused BOOL finished){
                    if (!self.lensDragging) self.lensView.layer.zPosition=0;
                }];
                self.lastSelectedTabIndex=target.tag;
                NSUInteger idx=(NSUInteger)target.tag;
                if (idx<self.entries.count && [self.entries[idx].role isEqual:@"create"]) {
                    [self openMenu:target];
                } else {
                    [self activateTab:target];
                }
            } else {
                self.lensView.layer.zPosition=0;
                MGSetLiquidLensLifted(self.lensView,self.nativeLens,NO,!lowPower,nil);
                [self syncSelection];
            }
            break;
        }
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            self.lensDragging=NO;
            self.lensView.layer.zPosition=0;
            MGSetLiquidLensLifted(self.lensView,self.nativeLens,NO,!lowPower,nil);
            [self syncSelection];
            break;
        }
        default: break;
    }
}
- (void)searchPressDown {
    if (UIAccessibilityIsReduceMotionEnabled() || NSProcessInfo.processInfo.isLowPowerModeEnabled) return;
    [self.haptics prepare];
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.68 initialSpringVelocity:0.4 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
        self.searchSurface.transform=CGAffineTransformMakeScale(1.08,1.08);
    } completion:nil];
}
- (void)searchPressUp {
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction animations:^{
        self.searchSurface.transform=CGAffineTransformIdentity;
    } completion:nil];
}
static BOOL MGDockIsLight(void) {
    CGFloat r=0,g=0,b=0;
    [MGBackgroundColor() getRed:&r green:&g blue:&b alpha:NULL];
    return r*.2126+g*.7152+b*.0722>.55;
}
- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    NSInteger idx=item.tag;
    if (idx<0 || (NSUInteger)idx>=self.entries.count) return;
    MGDockEntry *entry=self.entries[(NSUInteger)idx];
    if ([entry.role isEqual:@"create"]) {
        if (self.menuShield) { [self closeMenuAnimated]; return; }
        // Anchor popup cleanly above the M&S slot on mainTabBar.
        NSUInteger count=MAX(1,self.mainTabBar.items.count);
        NSUInteger pos=[self.mainTabBar.items indexOfObject:item];
        if (pos==NSNotFound) pos=count-1;
        CGFloat platterX=21.0, platterW=MAX(60,CGRectGetWidth(self.mainTabBar.bounds)-42.0);
        CGFloat slotW=platterW/(CGFloat)count;
        CGRect slotInBar=CGRectMake(platterX+slotW*(CGFloat)pos,0,slotW,62);
        CGRect slotInWin=[self.mainTabBar convertRect:slotInBar toView:self.window];
        [self openMenuFromRect:slotInWin anchorButton:nil];
        return;
    }
    if (self.menuShield) [self closeMenuAnimated];
    if (tabBar==self.mainTabBar) self.searchTabBar.selectedItem=nil;
    else if (tabBar==self.searchTabBar) self.mainTabBar.selectedItem=nil;
    [self activateEntryAtIndex:(NSUInteger)idx];
}
- (BOOL)placeInDock:(UIView *)dock {
    NSArray<MGDockEntry *> *entries=MGDockEntries(dock,self.window);
    if (!entries.count && dock==self.concealedDock) {
        BOOL usable=self.entries.count>0;
        for (MGDockEntry *entry in self.entries)
            if (![entry.role isEqual:@"create"] && !entry.controller && (!entry.control.window || ![entry.control isDescendantOfView:dock])) { usable=NO; break; }
        if (usable) entries=self.entries;
    }
    if (entries.count<2 || entries.count>5) return NO;
    NSUInteger create=[entries indexOfObjectPassingTest:^BOOL(MGDockEntry *entry,NSUInteger index,BOOL *stop) {
        (void)index; (void)stop; return [entry.role isEqual:@"create"];
    }];
    if (create==NSNotFound && entries.count<=4) {
        MGDockEntry *menu=[MGDockEntry new];
        menu.role=@"create"; menu.title=@"M&S"; menu.image=MGDockIconForRole(@"create"); menu.selectedImage=menu.image;
        entries=[entries arrayByAddingObject:menu];
        create=entries.count-1;
    }
    NSUInteger searchIdx=[entries indexOfObjectPassingTest:^BOOL(MGDockEntry *entry,NSUInteger index,BOOL *stop) {
        (void)index; (void)stop; return [entry.role isEqual:@"search"];
    }];
    BOOL hasSearch=(searchIdx!=NSNotFound && entries.count>=3);
    NSUInteger pillCount=hasSearch ? entries.count-1 : entries.count;
    CGRect winBounds=self.window.bounds;
    UIEdgeInsets insets=self.window.safeAreaInsets;
    if (create==NSNotFound || pillCount==0 || CGRectGetHeight(winBounds)<100) return NO;

    BOOL entriesChanged=![self matchesEntries:entries];
    if (entriesChanged) {
        [self closeMenu];
        self.entries=entries;
        self.searchEntryIndex=hasSearch ? searchIdx : NSNotFound;
        self.lensPositioned=NO;
        self.nativeBarNeedsRebuild=YES;
    }

    // Native iOS 26 Apple Music Liquid Glass UITabBar (main pill + separate circular Search UITabBar).
    if (MGUseNativeLiquidGlass()) {
        self.nativeBarMode=YES;
        if (!self.dockHost) {
            self.dockHost=[[MGDockHostView alloc] initWithFrame:CGRectZero];
            self.dockHost.accessibilityIdentifier=@"mg.dockHost";
            self.dockHost.backgroundColor=UIColor.clearColor;
            self.dockHost.clipsToBounds=NO;
            [self.window addSubview:self.dockHost];
        }
        if (!self.mainTabBar) {
            self.mainTabBar=[[MGSystemTabBar alloc] initWithFrame:CGRectZero];
            self.mainTabBar.accessibilityIdentifier=@"mg.systemTabBar";
            self.mainTabBar.delegate=self;
            [self.dockHost addSubview:self.mainTabBar];
        }
        if (!self.searchTabBar) {
            self.searchTabBar=[[MGSystemTabBar alloc] initWithFrame:CGRectZero];
            self.searchTabBar.accessibilityIdentifier=@"mg.searchTabBar";
            self.searchTabBar.delegate=self;
            [self.dockHost addSubview:self.searchTabBar];
        }

        CGFloat winW=CGRectGetWidth(winBounds), winH=CGRectGetHeight(winBounds);
        CGFloat fitH=[self.mainTabBar sizeThatFits:CGSizeMake(winW,49)].height;
        CGFloat hostH=(fitH>=62 && fitH<=120) ? fitH : MAX(83,62+insets.bottom);
        CGFloat hostY=winH-hostH;
        CGRect hostFrame=CGRectMake(0,hostY,winW,hostH);
        BOOL sizeChanged=fabs(CGRectGetWidth(self.dockHost.bounds)-winW)>0.5 || fabs(CGRectGetHeight(self.dockHost.bounds)-hostH)>0.5;
        if (!CGRectEqualToRect(self.dockHost.frame,hostFrame)) self.dockHost.frame=hostFrame;

        static const CGFloat kPlatterInset=21.0, kCircleW=62.0, kPlatterGap=12.0;
        if (hasSearch) {
            CGFloat searchW=kCircleW+2*kPlatterInset;
            CGFloat mainW=MAX(140,winW-searchW+2*kPlatterInset-kPlatterGap);
            CGRect mainF=CGRectMake(0,0,mainW,hostH);
            CGRect searchF=CGRectMake(winW-searchW,0,searchW,hostH);
            if (!CGRectEqualToRect(self.mainTabBar.frame,mainF)) self.mainTabBar.frame=mainF;
            if (!CGRectEqualToRect(self.searchTabBar.frame,searchF)) self.searchTabBar.frame=searchF;
            self.mainTabBar.platterSideMargin=16.0;
            self.searchTabBar.platterSideMargin=16.0;
            self.searchTabBar.hidden=NO;
        } else {
            CGRect mainF=CGRectMake(0,0,winW,hostH);
            if (!CGRectEqualToRect(self.mainTabBar.frame,mainF)) self.mainTabBar.frame=mainF;
            self.mainTabBar.platterSideMargin=0;
            self.searchTabBar.hidden=YES;
        }

        UIUserInterfaceStyle uiStyle=MGDockIsLight() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
        UIColor *accent=MGAccentColor();
        self.mainTabBar.overrideUserInterfaceStyle=uiStyle;
        self.mainTabBar.tintColor=accent;
        self.searchTabBar.overrideUserInterfaceStyle=uiStyle;
        self.searchTabBar.tintColor=accent;

        [self.dockHost layoutIfNeeded];
        if (entriesChanged || self.nativeBarNeedsRebuild || sizeChanged || !self.mainTabBar.items.count) {
            NSMutableArray<UITabBarItem *> *mainItems=[NSMutableArray array];
            for (NSUInteger i=0; i<entries.count; i++) {
                if (hasSearch && i==searchIdx) continue;
                NSString *role=entries[i].role;
                NSString *title=(i==create) ? @"M&S" : entries[i].title;
                UITabBarItem *item=[[UITabBarItem alloc] initWithTitle:title image:MGDockIconForRoleState(role,NO) selectedImage:MGDockIconForRoleState(role,YES)];
                item.tag=(NSInteger)i;
                item.accessibilityLabel=title;
                if (i==create) item.accessibilityHint=@"Opens Manga and My Songs";
                [mainItems addObject:item];
            }
            [self.mainTabBar setItems:mainItems animated:NO];
            if (hasSearch) {
                UITabBarItem *sItem=[[UITabBarItem alloc] initWithTitle:nil image:MGDockIconForRoleState(@"search",NO) selectedImage:MGDockIconForRoleState(@"search",YES)];
                sItem.tag=(NSInteger)searchIdx;
                sItem.accessibilityLabel=@"Search";
                [self.searchTabBar setItems:@[sItem] animated:NO];
            } else {
                [self.searchTabBar setItems:@[] animated:NO];
            }
            self.nativeBarNeedsRebuild=NO;
            self.appearanceDirty=NO;
        }
        if (self.window.windowScene.activationState!=UISceneActivationStateForegroundActive) {
            self.nativeBarRevealedInactive=YES;
        }

        [self concealNativeDock:dock];
        self.dockContainer.hidden=YES;
        self.cover.hidden=YES;
        self.searchSurface.hidden=YES;
        self.dockHost.hidden=NO;
        self.button.hidden=YES;
        [self syncSelection];
        [self.window bringSubviewToFront:self.dockHost];
        MGSetDockDiagnostics(@"Native UITabBar");

        CGFloat topY=hostY;
        CGFloat playerWidth=MAX(200,winW-kPlatterInset*2);
        UIView *spotifyMini=MGSpotifyMiniPlayerView(self.window,topY);
        if (spotifyMini) MGStyleSpotifyMiniPlayer(spotifyMini);
        [self updatePlayerAbove:topY originX:kPlatterInset width:playerWidth];
        [self placeMenu];
        return YES;
    }

    // Fallback dock for Low Power Mode, Reduce Transparency, Glass OFF, or iOS < 26.
    self.nativeBarMode=NO;
    self.dockHost.hidden=YES;
    CGFloat sideMargin=16, gap=10, height=62;
    CGFloat bottomMargin=insets.bottom>0 ? MAX(10,insets.bottom*0.5) : 10;
    CGFloat bottomY=CGRectGetHeight(winBounds)-bottomMargin;
    CGRect dockRect=[dock convertRect:dock.bounds toView:self.window];
    CGFloat minTop=CGRectGetMinY(dockRect)+2;
    if (bottomY-height<minTop) {
        bottomY=MIN(CGRectGetHeight(winBounds)-6,minTop+height);
        if (bottomY-height<minTop) height=MAX(50,bottomY-minTop);
    }
    CGFloat topY=bottomY-height;
    CGFloat totalWidth=MIN(CGRectGetWidth(winBounds)-sideMargin*2,520);
    CGFloat originX=(CGRectGetWidth(winBounds)-totalWidth)/2;
    CGFloat pillWidth=hasSearch ? (totalWidth-height-gap) : totalWidth;
    if (pillWidth/pillCount<44) return NO;

    if (!self.dockContainer) {
        self.dockContainer=[[MGDockContainerView alloc] initWithEffect:nil];
        self.dockContainer.accessibilityIdentifier=@"mg.dockContainer";
        self.dockContainer.backgroundColor=UIColor.clearColor;
        self.dockContainer.contentView.backgroundColor=UIColor.clearColor;
        self.dockContainer.clipsToBounds=NO;
        [self.window addSubview:self.dockContainer];
    }
    if (!self.cover) {
        self.cover=MGCreateGlassView(height/2,YES,YES);
        self.cover.accessibilityIdentifier=@"mg.dockPill";
        self.tabs=[[UIStackView alloc] initWithFrame:CGRectZero];
        self.tabs.distribution=UIStackViewDistributionFillEqually;
        [self.cover.contentView addSubview:self.tabs];
        self.dockGesture=[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleDockGesture:)];
        self.dockGesture.minimumPressDuration=0.0;
        self.dockGesture.allowableMovement=CGFLOAT_MAX;
        self.dockGesture.cancelsTouchesInView=YES;
        [self.cover addGestureRecognizer:self.dockGesture];
        [self.dockContainer.contentView addSubview:self.cover];
    }
    if (!self.searchSurface) {
        self.searchSurface=MGCreateGlassView(height/2,YES,YES);
        self.searchSurface.accessibilityIdentifier=@"mg.searchPill";
        self.searchHighlight=[UIView new];
        self.searchHighlight.userInteractionEnabled=NO;
        self.searchButton=[UIButton buttonWithType:UIButtonTypeCustom];
        UIImageSymbolConfiguration *scfg=[UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightSemibold];
        [self.searchButton setImage:[[UIImage systemImageNamed:@"magnifyingglass" withConfiguration:scfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate] forState:UIControlStateNormal];
        self.searchButton.accessibilityLabel=@"Search";
        [self.searchButton addTarget:self action:@selector(searchPressDown) forControlEvents:UIControlEventTouchDown];
        [self.searchButton addTarget:self action:@selector(searchPressUp) forControlEvents:UIControlEventTouchUpInside|UIControlEventTouchUpOutside|UIControlEventTouchCancel];
        [self.searchButton addTarget:self action:@selector(activateTab:) forControlEvents:UIControlEventTouchUpInside];
        [self.searchSurface.contentView addSubview:self.searchHighlight];
        [self.searchSurface.contentView addSubview:self.searchButton];
        [self.dockContainer.contentView addSubview:self.searchSurface];
    }

    if (entriesChanged || !self.tabButtons.count) {
        for (UIView *view in self.tabs.arrangedSubviews) [view removeFromSuperview];
        NSMutableArray<MGDockButton *> *buttons=[NSMutableArray array];
        for (NSUInteger i=0;i<entries.count;i++) {
            if (hasSearch && i==searchIdx) continue;
            MGDockButton *button=[MGDockButton new]; button.tag=(NSInteger)i;
            button.caption.text=i==create ? @"M&S" : entries[i].title;
            button.accessibilityLabel=button.caption.text;
            if (i==create) button.accessibilityHint=@"Opens Manga and My Songs";
            [button addTarget:self action:i==create ? @selector(openMenu:) : @selector(activateTab:) forControlEvents:UIControlEventTouchUpInside];
            [self.tabs addArrangedSubview:button]; [buttons addObject:button];
        }
        self.tabButtons=buttons;
        if (hasSearch) self.searchButton.tag=(NSInteger)searchIdx;
    }

    self.dockContainer.frame=CGRectMake(originX,topY,totalWidth,height);
    self.cover.frame=CGRectMake(0,0,pillWidth,height);
    self.tabs.frame=CGRectInset(self.cover.bounds,5,3);
    [self.tabs layoutIfNeeded];
    if (hasSearch) {
        self.searchSurface.frame=CGRectMake(pillWidth+gap,0,height,height);
        self.searchHighlight.frame=CGRectInset(self.searchSurface.bounds,3,3);
        self.searchHighlight.layer.cornerRadius=CGRectGetHeight(self.searchHighlight.bounds)/2;
        self.searchButton.frame=self.searchSurface.bounds;
    }
    if (self.appearanceDirty || fabs(self.styledHeight-height)>0.5 || !self.lensView) {
        self.dockContainer.effect=nil;
        self.dockContainer.backgroundColor=UIColor.clearColor;
        self.dockContainer.contentView.backgroundColor=UIColor.clearColor;
        self.dockContainer.clipsToBounds=NO;
        MGStyleGlassSurface(self.cover,height/2,YES,YES);
        MGStyleGlassSurface(self.searchSurface,height/2,YES,YES);
        [self rebuildLiquidLens];
        self.styledHeight=height;
        self.appearanceDirty=NO;
    }
    [self concealNativeDock:dock];
    self.dockContainer.hidden=NO;
    self.cover.hidden=NO;
    self.searchSurface.hidden=!hasSearch;
    self.button.hidden=YES;
    [self syncSelection];
    [self.window bringSubviewToFront:self.dockContainer];
    MGSetDockDiagnostics(@"Fallback");
    UIView *spotifyMini=MGSpotifyMiniPlayerView(self.window,topY);
    if (spotifyMini) MGStyleSpotifyMiniPlayer(spotifyMini);
    [self updatePlayerAbove:topY originX:originX width:totalWidth];
    [self placeMenu];
    return YES;
}
- (void)closeMenu {
    [self.menuShield removeFromSuperview]; self.menuShield=nil;
    self.popup=nil; self.menuAnchor=nil; self.menuAnchorRect=CGRectZero;
    [self syncSelection];
}
- (void)closeMenuAnimated {
    UIControl *shield=self.menuShield;
    UIVisualEffectView *popup=self.popup;
    if (!shield) return;
    if (UIAccessibilityIsReduceMotionEnabled() || NSProcessInfo.processInfo.isLowPowerModeEnabled || !popup) {
        [self closeMenu];
        return;
    }
    self.menuShield=nil; self.popup=nil; self.menuAnchor=nil; self.menuAnchorRect=CGRectZero;
    [self syncSelection];
    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        popup.alpha=0;
        popup.transform=CGAffineTransformTranslate(CGAffineTransformMakeScale(0.86,0.86),0,14);
    } completion:^(__unused BOOL finished){
        [shield removeFromSuperview];
    }];
}
- (void)placeMenu {
    if (!self.menuShield) return;
    CGRect tab=CGRectZero;
    if (self.menuAnchor && self.menuAnchor.window) {
        tab=[self.menuAnchor convertRect:self.menuAnchor.bounds toView:self.window];
    } else if (!CGRectIsEmpty(self.menuAnchorRect)) {
        tab=self.menuAnchorRect;
    } else {
        return;
    }
    CGRect safe=self.window.safeAreaLayoutGuide.layoutFrame;
    CGFloat width=MIN(230,CGRectGetWidth(safe)-24), height=132;
    CGFloat x=MIN(CGRectGetMaxX(safe)-width-12,MAX(CGRectGetMinX(safe)+12,CGRectGetMidX(tab)-width/2));
    CGFloat y=MAX(CGRectGetMinY(safe)+8,CGRectGetMinY(tab)-height-10);
    self.menuShield.frame=self.window.bounds;
    CGAffineTransform saved=self.popup.transform;
    self.popup.transform=CGAffineTransformIdentity;
    self.popup.frame=CGRectMake(x,y,width,height);
    self.popup.transform=saved;
    [self.window bringSubviewToFront:self.menuShield];
}
- (void)openMenu:(UIButton *)anchor {
    if (self.menuShield) { [self closeMenuAnimated]; return; }
    CGRect rect=anchor.window ? [anchor convertRect:anchor.bounds toView:self.window] : CGRectZero;
    [self openMenuFromRect:rect anchorButton:anchor];
}
- (void)openMenuFromRect:(CGRect)anchorRect anchorButton:(UIButton *)anchor {
    if (self.menuShield) { [self closeMenuAnimated]; return; }
    self.menuAnchor=anchor;
    self.menuAnchorRect=anchorRect;
    self.menuShield=[[UIControl alloc] initWithFrame:self.window.bounds];
    self.menuShield.accessibilityIdentifier=@"mg.menuShield";
    self.menuShield.accessibilityViewIsModal=YES;
    [self.menuShield addTarget:self action:@selector(closeMenuAnimated) forControlEvents:UIControlEventTouchUpInside];
    self.popup=MGCreateGlassView(22,NO,NO);
    UIStackView *choices=[UIStackView new]; choices.axis=UILayoutConstraintAxisVertical;
    choices.distribution=UIStackViewDistributionFillEqually;
    for (NSUInteger i=0;i<2;i++) {
        UIButton *choice=[UIButton buttonWithType:UIButtonTypeSystem];
        NSString *title=i==0 ? @"Manga" : @"My Songs";
        [choice setTitle:title forState:UIControlStateNormal];
        [choice setImage:[UIImage systemImageNamed:i==0 ? @"book.closed" : @"music.note.list"] forState:UIControlStateNormal];
        choice.tintColor=MGTextColor();
        choice.tag=(NSInteger)i; [choice addTarget:self action:@selector(openDestination:) forControlEvents:UIControlEventTouchUpInside];
        [choices addArrangedSubview:choice];
    }
    UIButton *dismiss=[UIButton buttonWithType:UIButtonTypeSystem];
    [dismiss setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
    dismiss.accessibilityLabel=@"Close Manga and My Songs menu"; dismiss.tintColor=MGTextColor();
    [dismiss addTarget:self action:@selector(closeMenuAnimated) forControlEvents:UIControlEventTouchUpInside];
    choices.translatesAutoresizingMaskIntoConstraints=NO; dismiss.translatesAutoresizingMaskIntoConstraints=NO;
    UILabel *build=[UILabel new]; build.text=MGInstalledBuildDisplay();
    build.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption2];
    build.textColor=MGTextColor(); build.textAlignment=NSTextAlignmentCenter;
    build.adjustsFontSizeToFitWidth=YES; build.minimumScaleFactor=.75;
    build.translatesAutoresizingMaskIntoConstraints=NO;
    [self.popup.contentView addSubview:choices]; [self.popup.contentView addSubview:dismiss];
    [self.popup.contentView addSubview:build];
    UILayoutGuide *safe=self.popup.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [choices.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [choices.trailingAnchor constraintEqualToAnchor:dismiss.leadingAnchor],
        [choices.topAnchor constraintEqualToAnchor:safe.topAnchor], [choices.bottomAnchor constraintEqualToAnchor:build.topAnchor],
        [build.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor], [build.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [build.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor], [build.heightAnchor constraintEqualToConstant:18],
        [dismiss.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor], [dismiss.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [dismiss.widthAnchor constraintEqualToConstant:44], [dismiss.heightAnchor constraintEqualToConstant:44]
    ]];
    [self.menuShield addSubview:self.popup]; [self.window addSubview:self.menuShield];
    [self placeMenu]; [self syncSelection];
    if (!UIAccessibilityIsReduceMotionEnabled() && !NSProcessInfo.processInfo.isLowPowerModeEnabled) {
        self.popup.alpha=0;
        self.popup.transform=CGAffineTransformTranslate(CGAffineTransformMakeScale(0.84,0.84),0,18);
        [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.4 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.popup.alpha=1;
            self.popup.transform=CGAffineTransformIdentity;
        } completion:nil];
    }
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,choices.arrangedSubviews.firstObject);
}
- (void)openDestination:(UIButton *)choice {
    [self closeMenu];
    if (choice.tag==0) { MGPresentLibrary(self.window); return; }
    UIViewController *top=self.window.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top=top.presentedViewController;
    if (!top || top.isBeingDismissed || top.isBeingPresented) return;
    MGMusicViewController *music=[[MGMusicViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav=[[MGNavigationController alloc] initWithRootViewController:music];
    nav.modalPresentationStyle=UIModalPresentationPageSheet;
    music.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeSongs:)];
    [top presentViewController:nav animated:YES completion:nil];
}
- (void)closeSongs:(UIBarButtonItem *)sender {
    (void)sender;
    UIViewController *top=self.window.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top=top.presentedViewController;
    __weak typeof(self) weakSelf=self;
    [top dismissViewControllerAnimated:YES completion:^{
        [weakSelf schedule];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.05*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [weakSelf schedule]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ [weakSelf schedule]; });
    }];
}
- (UIButton *)miniButton:(NSString *)icon pointSize:(CGFloat)pt label:(NSString *)label action:(SEL)action {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg=[UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightBold];
    [button setImage:[UIImage systemImageNamed:icon withConfiguration:cfg] forState:UIControlStateNormal];
    button.tintColor=MGTextColor();
    button.accessibilityLabel=label;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}
- (void)updateMiniProgress {
    if (!self.playerProgressTrack || self.playerSurface.hidden) return;
    NSTimeInterval dur=MGSongPlayer.shared.duration;
    NSTimeInterval cur=MGSongPlayer.shared.currentTime;
    CGFloat frac=(dur>0) ? (CGFloat)MIN(1.0,MAX(0.0,cur/dur)) : 0;
    CGRect bounds=self.playerProgressTrack.bounds;
    self.playerProgressFill.frame=CGRectMake(0,0,CGRectGetWidth(bounds)*frac,CGRectGetHeight(bounds));
    self.playerProgressFill.backgroundColor=MGAccentColor();
}
- (void)syncProgressTimer {
    BOOL active=(UIApplication.sharedApplication.applicationState==UIApplicationStateActive);
    BOOL need=active && MGSongPlayer.shared.playing && !self.playerSurface.hidden;
    if (need && !self.progressTimer) {
        __weak typeof(self) weakSelf=self;
        self.progressTimer=[NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *t){ [weakSelf updateMiniProgress]; }];
        self.progressTimer.tolerance=0.1;
    } else if (!need && self.progressTimer) {
        [self.progressTimer invalidate]; self.progressTimer=nil;
    }
}
- (void)updatePlayerAbove:(CGFloat)dockTop originX:(CGFloat)originX width:(CGFloat)width {
    NSDictionary *song=MGSongPlayer.shared.currentSong;
    self.playerSurface.hidden=!song;
    if (!song) { [self syncProgressTimer]; return; }
    CGFloat height=58;
    if (!self.playerSurface) {
        self.playerSurface=MGCreateGlassView(height/2,YES,YES);
        self.playerSurface.accessibilityIdentifier=@"mg.miniPlayer";

        self.playerTapArea=[UIControl new];
        self.playerTapArea.accessibilityLabel=@"Open playback scrubber and audio effects";
        [self.playerTapArea addTarget:self action:@selector(openNowPlaying) forControlEvents:UIControlEventTouchUpInside];

        self.playerArtwork=[MGMiniArtworkView new];
        self.trackName=[UILabel new];
        self.trackName.font=[UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        self.trackName.lineBreakMode=NSLineBreakByTruncatingTail;
        self.trackName.userInteractionEnabled=NO;

        self.artistName=[UILabel new];
        self.artistName.font=[UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        self.artistName.lineBreakMode=NSLineBreakByTruncatingTail;
        self.artistName.userInteractionEnabled=NO;

        [self.playerTapArea addSubview:self.playerArtwork];
        [self.playerTapArea addSubview:self.trackName];
        [self.playerTapArea addSubview:self.artistName];

        self.pauseButton=[self miniButton:@"pause.fill" pointSize:19 label:@"Pause" action:@selector(toggleSong)];
        self.nextButton=[self miniButton:@"forward.fill" pointSize:17 label:@"Next" action:@selector(nextSong)];

        self.playerProgressTrack=[UIView new];
        self.playerProgressTrack.userInteractionEnabled=NO;
        self.playerProgressTrack.backgroundColor=[UIColor.whiteColor colorWithAlphaComponent:0.16];
        self.playerProgressTrack.layer.cornerRadius=1.25;
        self.playerProgressTrack.clipsToBounds=YES;
        self.playerProgressFill=[UIView new];
        self.playerProgressFill.userInteractionEnabled=NO;
        self.playerProgressFill.backgroundColor=MGAccentColor();
        [self.playerProgressTrack addSubview:self.playerProgressFill];

        [self.playerSurface.contentView addSubview:self.playerTapArea];
        [self.playerSurface.contentView addSubview:self.pauseButton];
        [self.playerSurface.contentView addSubview:self.nextButton];
        [self.playerSurface.contentView addSubview:self.playerProgressTrack];
        [self.window addSubview:self.playerSurface];
    }
    self.trackName.text=song[@"title"] ?: @"Untitled";
    self.trackName.textColor=MGTextColor();
    NSString *artist=song[@"artist"];
    self.artistName.text=artist.length ? artist : @"My Songs · tap for controls";
    self.artistName.textColor=[MGTextColor() colorWithAlphaComponent:0.65];
    BOOL playing=MGSongPlayer.shared.playing;
    UIImageSymbolConfiguration *pcfg=[UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightBold];
    [self.pauseButton setImage:[UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill" withConfiguration:pcfg] forState:UIControlStateNormal];
    self.pauseButton.tintColor=MGTextColor();
    self.nextButton.tintColor=MGTextColor();
    self.pauseButton.accessibilityLabel=playing ? @"Pause" : @"Play";

    CGFloat anchorTop=dockTop;
    CGRect spotifyBar=MGSpotifyMiniPlayerFrame(self.window,dockTop);
    if (!CGRectIsNull(spotifyBar) && CGRectGetMinY(spotifyBar)<anchorTop) {
        anchorTop=CGRectGetMinY(spotifyBar);
    }
    CGFloat playerY=MAX(self.window.safeAreaInsets.top+8,anchorTop-height-10);
    self.playerSurface.frame=CGRectMake(originX,playerY,width,height);

    CGFloat btnW=42, rightPad=8;
    self.nextButton.frame=CGRectMake(width-rightPad-btnW,0,btnW,height-4);
    self.pauseButton.frame=CGRectMake(CGRectGetMinX(self.nextButton.frame)-btnW,0,btnW,height-4);
    CGFloat tapW=MAX(0,CGRectGetMinX(self.pauseButton.frame));
    self.playerTapArea.frame=CGRectMake(0,0,tapW,height-4);
    self.playerArtwork.frame=CGRectMake(10,(height-42)/2,40,40);
    CGFloat textX=CGRectGetMaxX(self.playerArtwork.frame)+11;
    CGFloat textW=MAX(0,tapW-textX-8);
    self.trackName.frame=CGRectMake(textX,10,textW,19);
    self.artistName.frame=CGRectMake(textX,29,textW,16);
    self.playerProgressTrack.frame=CGRectMake(24,height-5,MAX(0,width-48),2.5);
    self.playerProgressTrack.backgroundColor=[MGTextColor() colorWithAlphaComponent:0.16];
    [self updateMiniProgress];
    [self syncProgressTimer];
    [self.window bringSubviewToFront:self.playerSurface];
}
- (void)toggleSong { [MGSongPlayer.shared toggle:MGSongPlayer.shared.currentSong error:NULL]; }
- (void)previousSong { [MGSongPlayer.shared advance:-1 error:NULL]; }
- (void)nextSong { [MGSongPlayer.shared advance:1 error:NULL]; }
- (void)openNowPlaying {
    UIViewController *root=self.window.rootViewController;
    if (!root || (root.presentedViewController && !root.presentedViewController.isBeingDismissed)) return;
    MGShowCurrentSongEffects(root);
}
- (void)syncSelection {
    if (self.lensDragging) return;
    NSInteger selected=-1;
    for (NSUInteger i=0; i<self.entries.count; i++) {
        MGDockEntry *entry=self.entries[i];
        if ((entry.controller && entry.controller.selectedIndex==entry.originalIndex) || entry.control.selected || (entry.control.accessibilityTraits & UIAccessibilityTraitSelected)) { selected=(NSInteger)i; break; }
        if (entry.control && entry.control==self.lastActivated) selected=(NSInteger)i;
    }
    if (selected<0) selected=0;

    if (self.nativeBarMode && self.mainTabBar) {
        if (self.menuShield) {
            UITabBarItem *menuItem=nil;
            for (UITabBarItem *it in self.mainTabBar.items) {
                NSUInteger idx=(NSUInteger)it.tag;
                if (idx<self.entries.count && [self.entries[idx].role isEqual:@"create"]) { menuItem=it; break; }
            }
            if (menuItem && self.mainTabBar.selectedItem!=menuItem) self.mainTabBar.selectedItem=menuItem;
            self.searchTabBar.selectedItem=nil;
        } else if (self.searchEntryIndex!=NSNotFound && (NSInteger)self.searchEntryIndex==selected) {
            self.mainTabBar.selectedItem=nil;
            UITabBarItem *sItem=self.searchTabBar.items.firstObject;
            if (sItem && self.searchTabBar.selectedItem!=sItem) self.searchTabBar.selectedItem=sItem;
        } else {
            self.searchTabBar.selectedItem=nil;
            UITabBarItem *match=nil;
            for (UITabBarItem *it in self.mainTabBar.items) {
                if (it.tag==selected) { match=it; break; }
            }
            if (!match) match=self.mainTabBar.items.firstObject;
            if (match && self.mainTabBar.selectedItem!=match) self.mainTabBar.selectedItem=match;
        }
        return;
    }

    UIColor *activeHighlight=[MGTextColor() colorWithAlphaComponent:.16];
    MGDockButton *activeButton=nil;
    for (MGDockButton *button in self.tabButtons) {
        NSUInteger idx=(NSUInteger)button.tag;
        if (idx>=self.entries.count) continue;
        MGDockEntry *entry=self.entries[idx];
        BOOL isMenu=[entry.role isEqual:@"create"];
        BOOL active=isMenu ? button==self.menuAnchor : (!self.menuAnchor && (NSInteger)idx==selected);
        if (active) activeButton=button;
        UIColor *color=active ? MGAccentColor() : [MGTextColor() colorWithAlphaComponent:.90];
        UIImage *image=MGDockIconForRole(entry.role);
        button.glyph.image=image;
        button.glyph.tintColor=color; button.caption.textColor=color;
        button.highlight.backgroundColor=UIColor.clearColor;
        button.accessibilityTraits=UIAccessibilityTraitButton | (active ? UIAccessibilityTraitSelected : UIAccessibilityTraitNone);
    }
    if (self.lensView) {
        MGUpdateLiquidLensRestingColor(self.lensView,self.nativeLens,activeHighlight);
        if (activeButton) {
            CGRect targetRect=[self restingLensRectForButton:activeButton];
            BOOL changed=self.lensPositioned && self.lastSelectedTabIndex>=0 && self.lastSelectedTabIndex!=activeButton.tag;
            self.lensView.alpha=1.0;
            [self applyLensRestFrame:targetRect animated:changed briefLift:changed];
            self.lastSelectedTabIndex=activeButton.tag;
        } else {
            BOOL canAnim=!UIAccessibilityIsReduceMotionEnabled() && !NSProcessInfo.processInfo.isLowPowerModeEnabled;
            [UIView animateWithDuration:canAnim ? 0.20 : 0.0 animations:^{ self.lensView.alpha=0.0; }];
            self.lastSelectedTabIndex=-1;
        }
    }
    if (self.searchEntryIndex!=NSNotFound) {
        BOOL searchActive=(!self.menuAnchor && (NSInteger)self.searchEntryIndex==selected);
        self.searchButton.tintColor=searchActive ? MGAccentColor() : [MGTextColor() colorWithAlphaComponent:.92];
        self.searchHighlight.backgroundColor=searchActive ? activeHighlight : UIColor.clearColor;
        self.searchButton.accessibilityTraits=UIAccessibilityTraitButton | (searchActive ? UIAccessibilityTraitSelected : UIAccessibilityTraitNone);
    }
}
- (void)activateEntryAtIndex:(NSUInteger)index {
    if (index>=self.entries.count) return;
    MGDockEntry *entry=self.entries[index];
    if (entry.controller) {
        UITabBarController *controller=entry.controller;
        if (entry.originalIndex>=controller.viewControllers.count || entry.originalIndex>=controller.tabBar.items.count || controller.tabBar.items[entry.originalIndex]!=entry.originalItem) { [self schedule]; return; }
        UIViewController *target=controller.viewControllers[entry.originalIndex]; id<UITabBarControllerDelegate> delegate=controller.delegate;
        if ([delegate respondsToSelector:@selector(tabBarController:shouldSelectViewController:)] && ![delegate tabBarController:controller shouldSelectViewController:target]) { [self syncSelection]; return; }
        controller.selectedViewController=target;
        if ([delegate respondsToSelector:@selector(tabBarController:didSelectViewController:)]) [delegate tabBarController:controller didSelectViewController:target];
    } else {
        UIControl *source=entry.control;
        if (!source.window || !source.enabled) { [self schedule]; return; }
        self.lastActivated=source;
        UIControlEvents event=(source.allControlEvents & UIControlEventTouchUpInside) ? UIControlEventTouchUpInside : UIControlEventPrimaryActionTriggered;
        [source sendActionsForControlEvents:event];
    }
    [self syncSelection]; [self schedule];
}
- (void)activateTab:(UIButton *)button {
    if (button.tag<0 || (NSUInteger)button.tag>=self.entries.count) return;
    [self activateEntryAtIndex:(NSUInteger)button.tag];
}
- (void)hideCustomDock {
    self.dockHost.hidden=YES; self.dockContainer.hidden=YES; self.cover.hidden=YES; self.searchSurface.hidden=YES; self.playerSurface.hidden=YES; self.button.hidden=YES;
    [self syncProgressTimer];
    [self closeMenu];
}
- (void)updateDock {
    UIWindow *window=self.window;
    if (!window || !window.isKeyWindow || window.windowLevel!=UIWindowLevelNormal || UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) { [self hideCustomDock]; return; }
    UIViewController *presented=window.rootViewController.presentedViewController;
    if ((presented && !presented.isBeingDismissed) || !MGSpotifyWindow(window)) { [self hideCustomDock]; return; }
    BOOL besideCreate = [[[MGSettings shared] text:@"dockPosition"] isEqualToString:@"besideCreate"];
    if (!besideCreate) {
        [self restoreNativeDock];
        self.dock=nil; self.entries=nil; self.lastActivated=nil;
    }
    UIView *dock = besideCreate ? MGFindDock(window,self.concealedDock) : nil;
    if (dock && dock!=self.dock) { [self restoreNativeDock]; self.dock=dock; self.entries=nil; self.lastActivated=nil; }
    if (dock && [self placeInDock:dock]) return;
    self.dockHost.hidden=YES; self.dockContainer.hidden=YES; self.cover.hidden=YES; self.searchSurface.hidden=YES; self.playerSurface.hidden=YES;
    if (!besideCreate || !self.concealedDock.window) [self restoreNativeDock];
    if (![[MGSettings shared] flag:@"floatingFallback"] && ![[[MGSettings shared] text:@"dockPosition"] isEqualToString:@"floating"]) {
        self.button.hidden=YES; [self closeMenu]; return;
    }
    if (self.menuAnchor && self.menuAnchor!=self.button) [self closeMenu];
    if (!self.button) {
        self.button=[UIButton buttonWithType:UIButtonTypeSystem]; [self.button setTitle:@"M&S" forState:UIControlStateNormal]; [self.button setImage:[UIImage systemImageNamed:@"book.closed"] forState:UIControlStateNormal];
        self.button.accessibilityIdentifier=@"mg.floatingButton";
        self.button.accessibilityLabel=@"M&S"; [self.button addTarget:self action:@selector(openMenu:) forControlEvents:UIControlEventTouchUpInside];
        self.pan=[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]; [self.button addGestureRecognizer:self.pan]; [window addSubview:self.button];
    }
    MGStyleButton(self.button); self.button.hidden=NO;
    CGRect safe=window.safeAreaLayoutGuide.layoutFrame;
    if (CGPointEqualToPoint(self.floatingCenter,CGPointZero)) self.floatingCenter=CGPointMake(CGRectGetMaxX(safe)-66,CGRectGetMaxY(safe)-148);
    self.floatingCenter=CGPointMake(MIN(CGRectGetMaxX(safe)-56,MAX(CGRectGetMinX(safe)+56,self.floatingCenter.x)),MIN(CGRectGetMaxY(safe)-22,MAX(CGRectGetMinY(safe)+22,self.floatingCenter.y)));
    self.button.frame=CGRectMake(self.floatingCenter.x-52,self.floatingCenter.y-22,104,44); if (window.subviews.lastObject != self.button) [window bringSubviewToFront:self.button]; [self placeMenu];
}
- (void)drag:(UIPanGestureRecognizer *)gesture { CGPoint delta=[gesture translationInView:self.window]; self.floatingCenter=CGPointMake(self.button.center.x+delta.x,self.button.center.y+delta.y); [gesture setTranslation:CGPointZero inView:self.window]; [self refresh]; }
@end
static UIWindow *MGTrackWindow(UIView *source);
static void MGRefreshDock(UIWindow *window) {
    if (!NSThread.isMainThread) return;
    if (!window) window=MGTrackWindow(nil);
    if (!window || window.windowLevel!=UIWindowLevelNormal || !window.isKeyWindow) return;
    if (MGSpotifyWindow(window)) MGUpdateWindowWallpaper(window);
    MGDockCoordinator *coordinator=objc_getAssociatedObject(window,&MGDockCoordinatorKey);
    if (!coordinator) { coordinator=[MGDockCoordinator new]; coordinator.window=window; objc_setAssociatedObject(window,&MGDockCoordinatorKey,coordinator,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [coordinator schedule];
}
static void MGRefreshDockDelayed(UIWindow *window) {
    MGRefreshDock(window);
    __weak UIWindow *weakWindow=window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.05*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ MGRefreshDock(weakWindow); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{ MGRefreshDock(weakWindow); });
}
static UIWindow *MGTrackWindow(UIView *source) {
    if ([source isKindOfClass:UIView.class] && source.window) return source.window;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class] || scene.activationState!=UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows)
            if (window.isKeyWindow && window.windowLevel==UIWindowLevelNormal) return window;
    }
    return nil;
}

static NSDictionary *MGPendingTrack = nil;
static __weak UIWindow *MGPendingTrackWindow = nil;
static CFTimeInterval MGPendingTrackTime = 0;

static void MGRecordPendingTrackMenu(id identifier, NSString *title, NSArray *artists, UIView *sender) {
    NSString *track=MGSpotifyTrackKey(identifier);
    if (!track || ![title isKindOfClass:NSString.class] || !title.length) return;
    NSMutableArray *names=[NSMutableArray array];
    if ([artists isKindOfClass:NSArray.class]) for (id artist in artists) {
        id name=[artist isKindOfClass:NSString.class] ? artist :
            [artist respondsToSelector:@selector(name)] ? ((id(*)(id,SEL))objc_msgSend)(artist,@selector(name)) : nil;
        if ([name isKindOfClass:NSString.class] && [name length]) [names addObject:name];
    }
    MGPendingTrack=@{@"track":track,@"title":title,@"artist":[names componentsJoinedByString:@", "]};
    MGPendingTrackWindow=MGTrackWindow(sender);
    MGPendingTrackTime=CACurrentMediaTime();
}

static NSString *MGTrackEffectsSummary(NSString *track, NSString *title, NSString *artist) {
    NSDictionary *saved=MGTrackEffectsFor(track,title,artist);
    if (!saved) return @"Customize EQ, bass & speed for this song";
    float rate=[saved[@"rate"] floatValue] ?: 1.0f;
    float bass=[saved[@"bass"] floatValue];
    NSArray<NSString *> *eqNames=MGEQNames();
    NSInteger eqIndex=[saved[@"eq"] integerValue];
    if (eqIndex<0 || (NSUInteger)eqIndex>=eqNames.count) eqIndex=0;
    return [NSString stringWithFormat:@"%.2f× · +%.1f dB · %@",rate,bass,eqNames[(NSUInteger)eqIndex]];
}

@interface MGTrackMenuBar : UIVisualEffectView
@property(nonatomic,weak) UIViewController *menuController;
@property(nonatomic,weak) UIWindow *hostWindow;
@property(nonatomic,copy) NSString *track, *trackName, *artist;
@end

@implementation MGTrackMenuBar
- (instancetype)initWithTrack:(NSString *)track title:(NSString *)title artist:(NSString *)artist menu:(UIViewController *)menu window:(UIWindow *)window {
    if ((self=[super initWithEffect:MGUseNativeLiquidGlass() ? MGGlassEffectInteractive(YES) : nil])) {
        _track=[track copy]; _trackName=[title copy]; _artist=[artist copy];
        _menuController=menu; _hostWindow=window;
        self.accessibilityIdentifier=@"mg.trackMenuBar";
        MGStyleGlassSurface(self,20,NO,YES);
        UIButton *button=[UIButton buttonWithType:UIButtonTypeCustom];
        button.translatesAutoresizingMaskIntoConstraints=NO;
        button.accessibilityLabel=@"Audio Effects, EQ, Bass and Speed";
        [button addTarget:self action:@selector(openEffects) forControlEvents:UIControlEventTouchUpInside];
        UIImageView *icon=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"slider.horizontal.3"]];
        icon.tintColor=MGAccentColor(); icon.contentMode=UIViewContentModeScaleAspectFit;
        icon.userInteractionEnabled=NO;
        [icon.widthAnchor constraintEqualToConstant:24].active=YES;
        UILabel *heading=[UILabel new];
        heading.text=@"Audio Effects · EQ, Bass & Speed";
        heading.font=[UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        heading.textColor=MGTextColor(); heading.userInteractionEnabled=NO;
        UILabel *detail=[UILabel new];
        detail.text=MGTrackEffectsSummary(track,title,artist);
        detail.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
        detail.textColor=[MGTextColor() colorWithAlphaComponent:.72]; detail.userInteractionEnabled=NO;
        UIStackView *labels=[[UIStackView alloc] initWithArrangedSubviews:@[heading,detail]];
        labels.axis=UILayoutConstraintAxisVertical; labels.spacing=2; labels.userInteractionEnabled=NO;
        UIImageView *chevron=[[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
        chevron.tintColor=[MGTextColor() colorWithAlphaComponent:.55]; chevron.contentMode=UIViewContentModeScaleAspectFit;
        chevron.userInteractionEnabled=NO;
        [chevron.widthAnchor constraintEqualToConstant:12].active=YES;
        UIStackView *row=[[UIStackView alloc] initWithArrangedSubviews:@[icon,labels,chevron]];
        row.axis=UILayoutConstraintAxisHorizontal; row.alignment=UIStackViewAlignmentCenter;
        row.spacing=12; row.userInteractionEnabled=NO; row.translatesAutoresizingMaskIntoConstraints=NO;
        [button addSubview:row];
        [self.contentView addSubview:button];
        [NSLayoutConstraint activateConstraints:@[
            [button.leadingAnchor constraintEqualToAnchor:self.contentView.leadingAnchor],
            [button.trailingAnchor constraintEqualToAnchor:self.contentView.trailingAnchor],
            [button.topAnchor constraintEqualToAnchor:self.contentView.topAnchor],
            [button.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor],
            [row.leadingAnchor constraintEqualToAnchor:button.leadingAnchor constant:16],
            [row.trailingAnchor constraintEqualToAnchor:button.trailingAnchor constant:-14],
            [row.centerYAnchor constraintEqualToAnchor:button.centerYAnchor]
        ]];
    }
    return self;
}
- (void)openEffects {
    UIWindow *window=self.hostWindow ?: MGTrackWindow(self);
    UIViewController *menu=self.menuController;
    NSString *track=self.track, *name=self.trackName, *artist=self.artist;
    if (!window) return;
    if (menu && menu.presentingViewController) {
        [menu dismissViewControllerAnimated:YES completion:^{
            MGShowPlaylistTrackEffects(window,track,name,artist);
        }];
    } else {
        MGShowPlaylistTrackEffects(window,track,name,artist);
    }
}
@end

static BOOL MGIsOwnController(UIViewController *controller) {
    if (!controller) return YES;
    if ([controller isKindOfClass:UIAlertController.class] || [controller isKindOfClass:UIDocumentPickerViewController.class]) return YES;
    NSString *name=NSStringFromClass(controller.class);
    if ([name hasPrefix:@"MG"] || [name hasPrefix:@"Manga"] || [name hasPrefix:@"PHPicker"]) return YES;
    if ([controller isKindOfClass:UINavigationController.class]) {
        UIViewController *root=((UINavigationController *)controller).viewControllers.firstObject;
        if (root && MGIsOwnController(root)) return YES;
    }
    return NO;
}

static void MGAttachTrackMenuBar(UIViewController *controller) {
    if (!MGPendingTrack || (CACurrentMediaTime()-MGPendingTrackTime)>3.0) return;
    UIViewController *presented=controller;
    while (presented.parentViewController) presented=presented.parentViewController;
    if (!presented.presentingViewController || !presented.isViewLoaded || !presented.view.window) return;
    if (MGIsOwnController(presented) || objc_getAssociatedObject(presented,&MGTrackMenuBarKey)) return;
    NSDictionary *info=MGPendingTrack;
    UIWindow *window=MGPendingTrackWindow ?: presented.view.window;
    MGPendingTrack=nil; MGPendingTrackWindow=nil;
    MGTrackMenuBar *bar=[[MGTrackMenuBar alloc] initWithTrack:info[@"track"] title:info[@"title"] artist:info[@"artist"] menu:presented window:window];
    bar.translatesAutoresizingMaskIntoConstraints=NO;
    [presented.view addSubview:bar];
    UILayoutGuide *safe=presented.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [bar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [bar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [bar.heightAnchor constraintEqualToConstant:56]
    ]];
    objc_setAssociatedObject(presented,&MGTrackMenuBarKey,bar,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [presented.view bringSubviewToFront:bar];
}

%group MGTrackMenuFactoryHooks
%hook SPTContextMenuPresenterFactoryImplementation
- (id)contextMenuPresenterForTrackWithTrackURI:(id)uri trackName:(NSString *)title trackMetadata:(id)metadata playable:(BOOL)playable imageURL:(id)image artists:(NSArray *)artists albumName:(id)album albumURI:(id)albumURI viewURI:(id)viewURI contextSourceURI:(id)source metadataTitle:(id)subtitle logContext:(id)log senderView:(UIView *)sender options:(id)options actions:(NSArray *)actions {
    MGRecordPendingTrackMenu(uri,title,artists,sender);
    return %orig;
}
- (id)contextMenuPresenterForTrackWithTrackURL:(id)url trackName:(NSString *)title trackMetadata:(id)metadata playable:(BOOL)playable imageURL:(id)image artists:(NSArray *)artists albumName:(id)album albumURL:(id)albumURL viewURL:(id)viewURL contextSourceURL:(id)source formatListType:(id)format metadataTitle:(id)subtitle logContextIphone:(id)phone logContextIpad:(id)pad senderView:(UIView *)sender options:(id)options extraTasks:(NSArray *)tasks {
    MGRecordPendingTrackMenu(url,title,artists,sender);
    return %orig;
}
%end
%end

%group MGSwiftTrackMenuFactoryHooks
%hook MGSwiftTrackMenuFactory
- (id)contextMenuPresenterForTrackWithTrackURI:(id)uri trackName:(NSString *)title trackMetadata:(id)metadata playable:(BOOL)playable imageURL:(id)image artists:(NSArray *)artists albumName:(id)album albumURI:(id)albumURI viewURI:(id)viewURI contextSourceURI:(id)source metadataTitle:(id)subtitle logContext:(id)log senderView:(UIView *)sender options:(id)options actions:(NSArray *)actions {
    MGRecordPendingTrackMenu(uri,title,artists,sender);
    return %orig;
}
%end
%end

%group MGSpotifyDockHooks
%hook MGSpotifyTabBarView
- (void)setHidden:(BOOL)hidden {
    if (objc_getAssociatedObject(self,&MGConcealedDockKey)) { %orig(YES); return; }
    %orig(hidden);
}
- (void)setAlpha:(CGFloat)alpha {
    if (objc_getAssociatedObject(self,&MGConcealedDockKey)) { %orig(0); return; }
    %orig(alpha);
}
- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self,&MGConcealedDockKey)) {
        UIView *view=(UIView *)self;
        view.layer.opacity=0; view.userInteractionEnabled=NO;
    }
    MGRefreshDock(((UIView *)self).window);
}
%end
%end

%group MGSpotifyDockContainerHooks
%hook MGSpotifyTabBarContainer
- (void)viewDidLayoutSubviews { %orig; MGRefreshDock(((UIViewController *)self).view.window); }
%end
%end

%group MGSpotifyMiniPlayerContainerHooks
%hook MGSpotifyNowPlayingBarContainer
- (void)viewDidLayoutSubviews {
    %orig;
    MGStyleSpotifyMiniPlayerContainer((UIViewController *)self);
}
%end
%end

%group MGSpotifyMiniPlayerBarHooks
%hook MGSpotifyNowPlayingBarController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *vc=(UIViewController *)self;
    UIViewController *parent=vc.parentViewController;
    if (parent && [NSStringFromClass(parent.class) containsString:@"NowPlayingBarContainer"]) {
        MGStyleSpotifyMiniPlayerContainer(parent);
    } else if (vc.isViewLoaded && vc.view.window) {
        MGStyleSpotifyMiniPlayer(vc.view);
    }
}
%end
%end

%group MGFunkisHomeHooks
%hook MGFunkisHomeController
- (void)viewDidLayoutSubviews { %orig; MGMountVersionFooter(self); }
%end
%end

%group MangaGlassHooks
%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if (self==NSBundle.mainBundle && [key isEqualToString:@"UIDesignRequiresCompatibility"] && [[MGSettings shared] flag:@"glass"]) {
        return @NO;
    }
    return %orig;
}
%end
%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (color && MGShouldClearLayerColor(self, color)) {
        self.opaque=NO;
        %orig(NULL);
        return;
    }
    %orig(color);
}
%end
%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    %orig(MGFilterGradientColors(self, colors));
}
%end
%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGStyleHostController(self);
    MGMountVersionFooter(self);
    MGAttachTrackMenuBar(self);
    MGRefreshDock(self.view.window);
}
- (void)viewDidLayoutSubviews {
    %orig;
    MGStyleHostControllerLayout(self);
    UIView *bar=objc_getAssociatedObject(self,&MGTrackMenuBarKey);
    if (bar && bar.superview==self.view) [self.view bringSubviewToFront:bar];
}
%end
%hook UIScrollView
- (void)layoutSubviews { %orig; MGPlaceVersionFooter(self); }
%end
%hook UINavigationBar
- (void)didMoveToWindow {
    %orig;
    if (self.window) MGStyleBar(self);
}
%end
%hook UITabBar
- (void)setHidden:(BOOL)hidden {
    if ([self isKindOfClass:MGSystemTabBar.class]) { %orig(hidden); return; }
    if (objc_getAssociatedObject(self,&MGConcealedDockKey)) { %orig(YES); return; }
    %orig(hidden);
}
- (void)setAlpha:(CGFloat)alpha {
    if ([self isKindOfClass:MGSystemTabBar.class]) { %orig(alpha); return; }
    if (objc_getAssociatedObject(self,&MGConcealedDockKey)) { %orig(0); return; }
    %orig(alpha);
}
- (void)layoutSubviews {
    %orig;
    if ([self isKindOfClass:MGSystemTabBar.class]) return;
    if (objc_getAssociatedObject(self,&MGConcealedDockKey)) {
        self.layer.opacity=0; self.userInteractionEnabled=NO;
    }
    MGRefreshDock(self.window);
}
- (void)didMoveToWindow {
    %orig;
    if ([self isKindOfClass:MGSystemTabBar.class]) return;
    if (self.window) { MGStyleBar(self); MGRefreshDock(self.window); }
}
%end
%hook UIToolbar
- (void)didMoveToWindow {
    %orig;
    if (self.window) MGStyleBar(self);
}
%end
%hook UIButton
- (void)didMoveToWindow {
    %orig;
    MGStyleHostControl(self);
}
%end
%hook UILabel
- (void)didMoveToWindow {
    %orig;
    MGStyleHostControl(self);
}
%end
%hook UITableView
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
- (void)layoutSubviews {
    %orig;
    if (self.backgroundColor && self.backgroundColor!=UIColor.clearColor) MGStyleHostListSurface(self);
}
%end
%hook UICollectionView
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
- (void)layoutSubviews {
    %orig;
    if (self.backgroundColor && self.backgroundColor!=UIColor.clearColor) MGStyleHostListSurface(self);
}
%end
%hook UITableViewCell
- (void)layoutSubviews { %orig; MGStyleHostListSurface(self); MGUpdateOfflineRow(self); }
- (void)prepareForReuse { MGClearOfflineRow(self); %orig; }
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
%end
%hook UITableViewHeaderFooterView
- (void)layoutSubviews { %orig; MGStyleHostListSurface(self); }
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
%end
%hook UICollectionReusableView
- (void)layoutSubviews { %orig; if (![self isKindOfClass:UICollectionViewCell.class]) MGStyleHostListSurface(self); }
- (void)didMoveToWindow {
    %orig;
    if (![self isKindOfClass:UICollectionViewCell.class]) MGStyleHostListSurface(self);
}
%end
%hook UICollectionViewCell
- (void)layoutSubviews { %orig; MGStyleHostListSurface(self); MGUpdateOfflineRow(self); }
- (void)prepareForReuse { MGClearOfflineRow(self); %orig; }
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
%end
%hook UIPresentationController
- (void)dismissalTransitionDidEnd:(BOOL)completed {
    %orig;
    if (completed) {
        UIWindow *w=self.presentingViewController.viewIfLoaded.window ?: self.containerView.window;
        MGRefreshDockDelayed(w);
    }
}
- (void)presentationTransitionDidEnd:(BOOL)completed {
    %orig;
    UIWindow *w=self.presentingViewController.viewIfLoaded.window ?: self.containerView.window;
    MGRefreshDockDelayed(w);
}
%end
%hook UIWindow
- (void)resignKeyWindow {
    %orig;
    [objc_getAssociatedObject(self,&MGDockCoordinatorKey) schedule];
}
- (void)becomeKeyWindow {
    %orig;
    if (MGSpotifyWindow(self)) MGUpdateWindowWallpaper(self);
    MGRefreshDock(self);
}
%end
%end
%ctor {
    @autoreleasepool {
        NSString *bundle=[NSBundle mainBundle].bundleIdentifier.lowercaseString;
        if ([bundle containsString:@"spotify"] || NSClassFromString(@"SPTNowPlayingViewController")) {
            // Patch UIDesignRequiresCompatibility -> NO before UIApplicationMain initializes UIKit.
            MGEnableLiquidGlassRuntime();
            MGStreamEffectsStart();
            %init(MangaGlassHooks);
            Class legacy=objc_getClass("SPTContextMenuPresenterFactoryImplementation");
            if (legacy) { %init(MGTrackMenuFactoryHooks); }
            Class menu=objc_getClass("_TtC37ContextMenu_PlatformLegacyAdapterImpl16PresenterFactory");
            if (menu) { %init(MGSwiftTrackMenuFactoryHooks, MGSwiftTrackMenuFactory=menu); }
            Class dock=objc_getClass("_TtC23NavigationUI_TabBarImpl10TabBarView");
            if (dock) { %init(MGSpotifyDockHooks, MGSpotifyTabBarView=dock); }
            Class container=objc_getClass("_TtC23NavigationUI_TabBarImpl15TabBarContainer");
            if (container) { %init(MGSpotifyDockContainerHooks, MGSpotifyTabBarContainer=container); }
            Class miniContainer=objc_getClass("_TtC18NowPlaying_BarImpl36NowPlayingBarContainerViewController");
            if (miniContainer) { %init(MGSpotifyMiniPlayerContainerHooks, MGSpotifyNowPlayingBarContainer=miniContainer); }
            Class miniBar=objc_getClass("_TtC18NowPlaying_BarImpl27NowPlayingBarViewController");
            if (miniBar) { %init(MGSpotifyMiniPlayerBarHooks, MGSpotifyNowPlayingBarController=miniBar); }
            Class home=objc_getClass("_TtC19Home_FunkisPageImpl20FunkisViewController");
            if (home) { %init(MGFunkisHomeHooks, MGFunkisHomeController=home); }
        }
    }
}
