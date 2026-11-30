#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "MangaViewController.h"
#import "MGGlass.h"
#import "MGSettings.h"
#import "MGOfflineRows.h"
#import "MGSongPlayer.h"
#import "MGMusicViewController.h"
#import "MGSongStore.h"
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
        _caption.font=[UIFont preferredFontForTextStyle:UIFontTextStyleCaption2];
        _caption.adjustsFontForContentSizeCategory=YES; _caption.adjustsFontSizeToFitWidth=YES;
        _caption.minimumScaleFactor=.75;
        _glyph.userInteractionEnabled=NO; _caption.userInteractionEnabled=NO;
        [self addSubview:_highlight]; [self addSubview:_glyph]; [self addSubview:_caption];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds=self.bounds;
    self.highlight.frame=CGRectInset(bounds,2,1);
    self.highlight.layer.cornerRadius=CGRectGetHeight(self.highlight.bounds)/2;
    self.glyph.frame=CGRectMake((CGRectGetWidth(bounds)-24)/2,7,24,24);
    self.caption.frame=CGRectMake(2,CGRectGetHeight(bounds)-20,MAX(0,CGRectGetWidth(bounds)-4),16);
}
@end

static void MGStylePill(UIVisualEffectView *surface, CGFloat radius) {
    BOOL glass=[[MGSettings shared] flag:@"glass"] && !UIAccessibilityIsReduceTransparencyEnabled();
    surface.effect=glass ? MGGlassEffect() : nil;
    surface.contentView.backgroundColor=[MGBackgroundColor() colorWithAlphaComponent:glass ? .24 : 1];
    surface.clipsToBounds=YES; surface.layer.cornerCurve=kCACornerCurveContinuous;
    surface.layer.cornerRadius=radius; surface.layer.borderWidth=1.0/UIScreen.mainScreen.scale;
    surface.layer.borderColor=[MGTextColor() colorWithAlphaComponent:.24].CGColor;
}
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
static char MGDockCoordinatorKey, MGHomeFooterKey;
NSString *MGInstalledBuildDisplay(void) { return @"MangaGlass 3.4.2 · " @MG_STRINGIFY(MG_BUILD_SHA); }

static void MGPlaceVersionFooter(UIScrollView *scroll) {
    UILabel *label=objc_getAssociatedObject(scroll,&MGHomeFooterKey);
    if (!label || !scroll.contentSize.height) return;
    CGFloat y=MAX(scroll.contentSize.height,scroll.bounds.size.height-scroll.adjustedContentInset.bottom-28);
    label.frame=CGRectMake(8,y,MAX(0,scroll.bounds.size.width-16),28);
}
static void MGMountVersionFooter(UIViewController *controller) {
    NSString *name=NSStringFromClass(controller.class).lowercaseString;
    BOOL home=[name hasPrefix:@"spthome"] || [name containsString:@"home_funkispageimpl"] || [name containsString:@"home_evopageimpl"];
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
    label.backgroundColor=MGBackgroundColor(); label.textAlignment=NSTextAlignmentCenter;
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
@interface MGDockCoordinator : NSObject
@property (nonatomic, weak) UIWindow *window;
@property (nonatomic, weak) UIView *dock;
@property (nonatomic, weak) UIView *concealedDock;
@property (nonatomic) float dockOpacity;
@property (nonatomic) BOOL dockAccessibilityHidden, dockInteractionEnabled;
@property (nonatomic, strong) UIVisualEffectView *cover, *playerSurface, *popup;
@property (nonatomic, strong) UIControl *menuShield;
@property (nonatomic, weak) UIButton *menuAnchor;
@property (nonatomic, strong) UIStackView *tabs;
@property (nonatomic, copy) NSArray<MGDockButton *> *tabButtons;
@property (nonatomic, copy) NSArray<MGDockEntry *> *entries;
@property (nonatomic, strong) UIButton *button;
@property (nonatomic, strong) UIStackView *player;
@property (nonatomic, strong) UIButton *pauseButton;
@property (nonatomic, strong) UILabel *trackName;
@property (nonatomic, strong) UIPanGestureRecognizer *pan;
@property (nonatomic) BOOL queued, refreshing, appearanceDirty;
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
static NSString *MGDockTitle(NSString *role) { return @{@"home":@"Home",@"search":@"Search",@"library":@"Library",@"create":@"Create"}[role]; }
static NSString *MGDockSymbol(NSString *role, BOOL selected) {
    if ([role isEqualToString:@"home"]) return selected ? @"house.fill" : @"house";
    if ([role isEqualToString:@"library"]) return selected ? @"books.vertical.fill" : @"books.vertical";
    if ([role isEqualToString:@"create"]) return @"plus";
    return @"magnifyingglass";
}
static UIView *MGFindDock(UIWindow *window, UIView *concealedDock) {
    NSMutableArray<UIView *> *queue=[window.subviews mutableCopy];
    for (NSUInteger i=0; i<queue.count && i<400; i++) {
        UIView *view=queue[i];
        if (view.hidden || (view!=concealedDock && view.alpha<.01)) continue;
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
                MGDockEntry *entry=[MGDockEntry new]; entry.controller=controller; entry.originalItem=item; entry.originalIndex=i; entry.role=role; entry.title=item.title.length ? item.title : MGDockTitle(role);
                entry.image=item.image ?: [UIImage systemImageNamed:MGDockSymbol(role,NO)]; entry.selectedImage=item.selectedImage ?: [UIImage systemImageNamed:MGDockSymbol(role,YES)]; [result addObject:entry];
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
                    MGDockEntry *entry=[MGDockEntry new]; entry.control=control; entry.role=role; entry.title=MGDockTitle(role); entry.image=[UIImage systemImageNamed:MGDockSymbol(role,NO)]; entry.selectedImage=[UIImage systemImageNamed:MGDockSymbol(role,YES)]; [result addObject:entry]; continue;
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
        for (NSString *name in @[MGSettingsDidChangeNotification,UIAccessibilityReduceTransparencyStatusDidChangeNotification,UIDeviceOrientationDidChangeNotification,UIApplicationDidBecomeActiveNotification,UIApplicationWillResignActiveNotification,MGSongPlaybackChanged]) [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(changed:) name:name object:nil];
    } return self;
}
- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }
- (void)changed:(NSNotification *)notification { if (MGIsAppearancePreference(notification.userInfo[@"key"]) || [notification.name isEqual:UIAccessibilityReduceTransparencyStatusDidChangeNotification]) { self.appearanceDirty=YES; if (self.playerSurface) MGStylePill(self.playerSurface,24); } [self schedule]; }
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
- (void)restoreNativeDock {
    UIView *dock=self.concealedDock;
    if (!dock) return;
    if (dock.layer.opacity==0) dock.layer.opacity=self.dockOpacity;
    dock.accessibilityElementsHidden=self.dockAccessibilityHidden;
    dock.userInteractionEnabled=self.dockInteractionEnabled;
    self.concealedDock=nil;
}
- (void)concealNativeDock:(UIView *)dock {
    if (self.concealedDock!=dock) {
        [self restoreNativeDock];
        self.concealedDock=dock; self.dockOpacity=dock.layer.opacity;
        self.dockAccessibilityHidden=dock.accessibilityElementsHidden;
        self.dockInteractionEnabled=dock.userInteractionEnabled;
    }
    dock.layer.opacity=0;
    dock.accessibilityElementsHidden=YES;
    dock.userInteractionEnabled=NO;
}
- (BOOL)placeInDock:(UIView *)dock {
    NSArray<MGDockEntry *> *entries=MGDockEntries(dock,self.window);
    if (!entries.count && dock==self.concealedDock) {
        BOOL usable=self.entries.count>0;
        for (MGDockEntry *entry in self.entries)
            if (!entry.controller && (!entry.control.window || ![entry.control isDescendantOfView:dock])) { usable=NO; break; }
        if (usable) entries=self.entries;
    }
    if (entries.count<2 || entries.count>5) return NO;
    NSUInteger create=[entries indexOfObjectPassingTest:^BOOL(MGDockEntry *entry,NSUInteger index,BOOL *stop) {
        (void)index; (void)stop; return [entry.role isEqual:@"create"];
    }];
    CGRect safe=self.window.safeAreaLayoutGuide.layoutFrame;
    CGFloat width=MIN(CGRectGetWidth(safe)-28,500), height=56;
    if (create==NSNotFound || width/entries.count<44 || CGRectGetHeight(safe)<height) return NO;
    if (!self.cover) {
        self.cover=[[UIVisualEffectView alloc] initWithEffect:nil];
        self.tabs=[[UIStackView alloc] initWithFrame:CGRectZero];
        self.tabs.distribution=UIStackViewDistributionFillEqually;
        [self.cover.contentView addSubview:self.tabs]; [self.window addSubview:self.cover];
    }
    if (![self matchesEntries:entries]) {
        [self closeMenu];
        self.entries=entries;
        for (UIView *view in self.tabs.arrangedSubviews) [view removeFromSuperview];
        NSMutableArray<MGDockButton *> *buttons=[NSMutableArray array];
        for (NSUInteger i=0;i<entries.count;i++) {
            MGDockButton *button=[MGDockButton new]; button.tag=(NSInteger)i;
            button.caption.text=i==create ? @"M&S" : entries[i].title;
            button.accessibilityLabel=button.caption.text;
            if (i==create) button.accessibilityHint=@"Opens Manga and My Songs";
            [button addTarget:self action:i==create ? @selector(openMenu:) : @selector(activateTab:) forControlEvents:UIControlEventTouchUpInside];
            [self.tabs addArrangedSubview:button]; [buttons addObject:button];
        }
        self.tabButtons=buttons;
    }
    self.cover.frame=CGRectMake(CGRectGetMidX(safe)-width/2,CGRectGetMaxY(safe)-height-6,width,height);
    self.tabs.frame=CGRectInset(self.cover.bounds,5,3);
    if (self.appearanceDirty || !self.cover.layer.cornerRadius) {
        MGStylePill(self.cover,height/2); self.appearanceDirty=NO;
    }
    [self concealNativeDock:dock];
    self.cover.hidden=NO; self.button.hidden=YES;
    [self syncSelection];
    [self.window bringSubviewToFront:self.cover];
    [self updatePlayerAbove:CGRectGetMinY(self.cover.frame)];
    [self placeMenu];
    return YES;
}
- (void)closeMenu {
    [self.menuShield removeFromSuperview]; self.menuShield=nil;
    self.popup=nil; self.menuAnchor=nil;
    [self syncSelection];
}
- (void)placeMenu {
    UIButton *anchor=self.menuAnchor;
    if (!self.menuShield || !anchor.window) return;
    CGRect safe=self.window.safeAreaLayoutGuide.layoutFrame;
    CGRect tab=[anchor convertRect:anchor.bounds toView:self.window];
    CGFloat width=MIN(230,CGRectGetWidth(safe)-24), height=132;
    CGFloat x=MIN(CGRectGetMaxX(safe)-width-12,MAX(CGRectGetMinX(safe)+12,CGRectGetMidX(tab)-width/2));
    CGFloat y=MAX(CGRectGetMinY(safe)+8,CGRectGetMinY(tab)-height-10);
    self.menuShield.frame=self.window.bounds;
    self.popup.frame=CGRectMake(x,y,width,height);
    [self.window bringSubviewToFront:self.menuShield];
}
- (void)openMenu:(UIButton *)anchor {
    if (self.menuShield) { [self closeMenu]; return; }
    self.menuAnchor=anchor;
    self.menuShield=[[UIControl alloc] initWithFrame:self.window.bounds];
    self.menuShield.accessibilityViewIsModal=YES;
    [self.menuShield addTarget:self action:@selector(closeMenu) forControlEvents:UIControlEventTouchUpInside];
    self.popup=[[UIVisualEffectView alloc] initWithEffect:nil];
    MGStylePill(self.popup,22);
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
    [dismiss addTarget:self action:@selector(closeMenu) forControlEvents:UIControlEventTouchUpInside];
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
    UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification,choices.arrangedSubviews.firstObject);
}
- (void)openDestination:(UIButton *)choice {
    [self closeMenu];
    if (choice.tag==0) { MGPresentLibrary(self.window); return; }
    UIViewController *root=self.window.rootViewController;
    if (!root || root.presentedViewController) return;
    MGMusicViewController *music=[[MGMusicViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav=[[MGNavigationController alloc] initWithRootViewController:music];
    nav.modalPresentationStyle=UIModalPresentationPageSheet;
    music.navigationItem.leftBarButtonItem=[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(closeSongs)];
    [root presentViewController:nav animated:YES completion:nil];
}
- (void)closeSongs { [self.window.rootViewController dismissViewControllerAnimated:YES completion:nil]; }
- (UIButton *)playerButton:(NSString *)icon label:(NSString *)label action:(SEL)action {
    UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:icon] forState:UIControlStateNormal];
    button.accessibilityLabel=label; [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.widthAnchor constraintEqualToConstant:39].active=YES; return button;
}
- (void)updatePlayerAbove:(CGFloat)top {
    NSDictionary *song=MGSongPlayer.shared.currentSong;
    self.playerSurface.hidden=!song;
    if (!song) return;
    if (!self.player) {
        self.trackName=[UILabel new]; self.trackName.font=[UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        [self.trackName setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        self.pauseButton=[self playerButton:@"pause.fill" label:@"Pause" action:@selector(toggleSong)];
        self.player=[[UIStackView alloc] initWithArrangedSubviews:@[self.trackName,[self playerButton:@"backward.end.fill" label:@"Previous" action:@selector(previousSong)],self.pauseButton,[self playerButton:@"forward.end.fill" label:@"Next" action:@selector(nextSong)],[self playerButton:@"ellipsis" label:@"Audio effects and repeat" action:@selector(songMenu:)] ]];
        self.player.layoutMarginsRelativeArrangement=YES; self.player.layoutMargins=UIEdgeInsetsMake(0,12,0,4);
        self.playerSurface=[[UIVisualEffectView alloc] initWithEffect:nil];
        [self.playerSurface.contentView addSubview:self.player]; [self.window addSubview:self.playerSurface];
        MGStylePill(self.playerSurface,24);
    }
    self.trackName.text=song[@"title"]; self.trackName.textColor=MGTextColor();
    BOOL playing=MGSongPlayer.shared.playing;
    [self.pauseButton setImage:[UIImage systemImageNamed:playing ? @"pause.fill" : @"play.fill"] forState:UIControlStateNormal];
    self.pauseButton.accessibilityLabel=playing ? @"Pause" : @"Play";
    self.playerSurface.frame=CGRectMake(CGRectGetMinX(self.cover.frame),top-56,CGRectGetWidth(self.cover.frame),48);
    self.player.frame=self.playerSurface.bounds;
    [self.window bringSubviewToFront:self.playerSurface];
}
- (void)toggleSong { [MGSongPlayer.shared toggle:MGSongPlayer.shared.currentSong error:NULL]; }
- (void)previousSong { [MGSongPlayer.shared advance:-1 error:NULL]; }
- (void)nextSong { [MGSongPlayer.shared advance:1 error:NULL]; }
- (void)songMenu:(UIButton *)button {
    UIViewController *root=self.window.rootViewController;
    if (!root || root.presentedViewController) return;
    UIAlertController *menu=[UIAlertController alertControllerWithTitle:@"My Songs" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"Audio effects" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){
        [menu dismissViewControllerAnimated:YES completion:^{ MGShowCurrentSongEffects(root); }];
    }]];
    NSString *repeat=MGSongPlayer.shared.repeat ? @"Turn repeat off" : @"Repeat queue";
    [menu addAction:[UIAlertAction actionWithTitle:repeat style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a){ MGSongPlayer.shared.repeat=!MGSongPlayer.shared.repeat; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Stop playback" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a){ [MGSongPlayer.shared stop]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView=button; menu.popoverPresentationController.sourceRect=button.bounds;
    [root presentViewController:menu animated:YES completion:nil];
}
- (void)syncSelection {
    NSInteger selected=-1;
    for (NSUInteger i=0; i<self.entries.count; i++) {
        MGDockEntry *entry=self.entries[i];
        if ((entry.controller && entry.controller.selectedIndex==entry.originalIndex) || entry.control.selected || (entry.control.accessibilityTraits & UIAccessibilityTraitSelected)) { selected=(NSInteger)i; break; }
        if (entry.control && entry.control==self.lastActivated) selected=(NSInteger)i;
    }
    if (selected<0) selected=0;
    for (NSUInteger i=0;i<self.tabButtons.count;i++) {
        MGDockButton *button=self.tabButtons[i]; MGDockEntry *entry=self.entries[i];
        BOOL isMenu=[entry.role isEqual:@"create"];
        BOOL active=isMenu ? button==self.menuAnchor : (NSInteger)i==selected;
        UIColor *color=active ? MGAccentColor() : MGTextColor();
        UIImage *image=isMenu ? [UIImage systemImageNamed:@"books.vertical"] : (active ? entry.selectedImage : entry.image);
        if (!image) image=[UIImage systemImageNamed:@"book.closed"];
        button.glyph.image=[image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        button.glyph.tintColor=color; button.caption.textColor=color;
        button.highlight.backgroundColor=active ? [MGAccentColor() colorWithAlphaComponent:.20] : UIColor.clearColor;
        button.accessibilityTraits=UIAccessibilityTraitButton | (active ? UIAccessibilityTraitSelected : UIAccessibilityTraitNone);
    }
}
- (void)activateTab:(UIButton *)button {
    if (button.tag<0 || (NSUInteger)button.tag>=self.entries.count) return;
    MGDockEntry *entry=self.entries[(NSUInteger)button.tag];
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
- (void)hideCustomDock {
    self.cover.hidden=YES; self.playerSurface.hidden=YES; self.button.hidden=YES;
    [self closeMenu];
}
- (void)updateDock {
    UIWindow *window=self.window;
    if (!window || !window.isKeyWindow || window.windowLevel!=UIWindowLevelNormal || UIApplication.sharedApplication.applicationState!=UIApplicationStateActive) { [self hideCustomDock]; return; }
    if (window.rootViewController.presentedViewController || !MGSpotifyWindow(window)) { [self hideCustomDock]; return; }
    BOOL besideCreate = [[[MGSettings shared] text:@"dockPosition"] isEqualToString:@"besideCreate"];
    UIView *dock = besideCreate ? MGFindDock(window,self.concealedDock) : nil;
    if (dock!=self.dock) { [self restoreNativeDock]; self.dock=dock; self.entries=nil; self.lastActivated=nil; }
    if (dock && [self placeInDock:dock]) return;
    self.cover.hidden=YES; self.playerSurface.hidden=YES;
    [self restoreNativeDock];
    if (![[MGSettings shared] flag:@"floatingFallback"] && ![[[MGSettings shared] text:@"dockPosition"] isEqualToString:@"floating"]) {
        self.button.hidden=YES; [self closeMenu]; return;
    }
    if (self.menuAnchor && self.menuAnchor!=self.button) [self closeMenu];
    if (!self.button) {
        self.button=[UIButton buttonWithType:UIButtonTypeSystem]; [self.button setTitle:@"M&S" forState:UIControlStateNormal]; [self.button setImage:[UIImage systemImageNamed:@"book.closed"] forState:UIControlStateNormal];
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
static void MGRefreshDock(UIWindow *window) {
    if (!NSThread.isMainThread || !window || window.windowLevel!=UIWindowLevelNormal || !window.isKeyWindow) return;
    MGDockCoordinator *coordinator=objc_getAssociatedObject(window,&MGDockCoordinatorKey);
    if (!coordinator) { coordinator=[MGDockCoordinator new]; coordinator.window=window; objc_setAssociatedObject(window,&MGDockCoordinatorKey,coordinator,OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    [coordinator schedule];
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

typedef struct { NSUInteger group, order; } MGMenuCategory;

@interface MGTrackEffectsAction : NSObject
@property(nonatomic,weak) UIWindow *window;
@property(nonatomic,copy) NSString *track, *trackName, *artist;
@end

@implementation MGTrackEffectsAction
- (NSString *)title { return @"MangaGlass Audio Effects"; }
- (NSString *)identifier { return @"com.custom.mangaglass.track.effects"; }
- (NSString *)accessibilityIdentifier { return self.identifier; }
- (BOOL)isDisabled { return NO; }
- (BOOL)shouldDismissContextMenuBeforePerformingAction { return YES; }
- (UIImage *)iconImage { return [UIImage systemImageNamed:@"slider.horizontal.3"]; }
- (NSInteger)style { return 0; }
- (MGMenuCategory)category { return (MGMenuCategory){0,0}; }
- (id)performAction {
    __weak UIWindow *window=self.window ?: MGTrackWindow(nil);
    NSString *track=self.track,*name=self.trackName,*artist=self.artist;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.32*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        if (window) MGShowPlaylistTrackEffects(window,track,name,artist);
    });
    Class task=NSClassFromString(@"SPTask");
    SEL completed=NSSelectorFromString(@"completedTask:");
    return [task respondsToSelector:completed] ? ((id(*)(id,SEL,id))objc_msgSend)(task,completed,nil) : nil;
}
@end

static NSArray *MGAddTrackEffects(NSArray *items, id identifier, NSString *title, NSArray *artists, UIView *sender, BOOL tasks) {
    NSString *track=MGSpotifyTrackKey(identifier);
    if (!track || ![title isKindOfClass:NSString.class] || !title.length || (items && ![items isKindOfClass:NSArray.class])) return items;
    Protocol *protocol=objc_getProtocol("SPTContextMenuAction");
    if (!protocol) return items;
    if (!class_conformsToProtocol(MGTrackEffectsAction.class,protocol)) class_addProtocol(MGTrackEffectsAction.class,protocol);
    SEL valueSelector=NSSelectorFromString(@"completedValue");
    for (id existing in items) {
        id action=tasks && [existing respondsToSelector:valueSelector] ? ((id(*)(id,SEL))objc_msgSend)(existing,valueSelector) : existing;
        if ([action isKindOfClass:MGTrackEffectsAction.class]) return items;
    }
    NSMutableArray *names=[NSMutableArray array];
    if ([artists isKindOfClass:NSArray.class]) for (id artist in artists) {
        id name=[artist isKindOfClass:NSString.class] ? artist :
            [artist respondsToSelector:@selector(name)] ? ((id(*)(id,SEL))objc_msgSend)(artist,@selector(name)) : nil;
        if ([name isKindOfClass:NSString.class] && [name length]) [names addObject:name];
    }
    MGTrackEffectsAction *action=[MGTrackEffectsAction new];
    action.track=track; action.trackName=title; action.artist=[names componentsJoinedByString:@", "]; action.window=MGTrackWindow(sender);
    id entry=action;
    if (tasks) {
        Class task=NSClassFromString(@"SPTask");
        SEL completed=NSSelectorFromString(@"completedTask:");
        if (![task respondsToSelector:completed]) return items;
        entry=((id(*)(id,SEL,id))objc_msgSend)(task,completed,action);
    }
    return entry ? [@[entry] arrayByAddingObjectsFromArray:items ?: @[]] : items;
}

%group MGTrackMenuFactoryHooks
%hook SPTContextMenuPresenterFactoryImplementation
- (id)contextMenuPresenterForTrackWithTrackURI:(id)uri trackName:(NSString *)title trackMetadata:(id)metadata playable:(BOOL)playable imageURL:(id)image artists:(NSArray *)artists albumName:(id)album albumURI:(id)albumURI viewURI:(id)viewURI contextSourceURI:(id)source metadataTitle:(id)subtitle logContext:(id)log senderView:(UIView *)sender options:(id)options actions:(NSArray *)actions {
    return %orig(uri,title,metadata,playable,image,artists,album,albumURI,viewURI,source,subtitle,log,sender,options,MGAddTrackEffects(actions,uri,title,artists,sender,NO));
}
- (id)contextMenuPresenterForTrackWithTrackURL:(id)url trackName:(NSString *)title trackMetadata:(id)metadata playable:(BOOL)playable imageURL:(id)image artists:(NSArray *)artists albumName:(id)album albumURL:(id)albumURL viewURL:(id)viewURL contextSourceURL:(id)source formatListType:(id)format metadataTitle:(id)subtitle logContextIphone:(id)phone logContextIpad:(id)pad senderView:(UIView *)sender options:(id)options extraTasks:(NSArray *)tasks {
    return %orig(url,title,metadata,playable,image,artists,album,albumURL,viewURL,source,format,subtitle,phone,pad,sender,options,MGAddTrackEffects(tasks,url,title,artists,sender,YES));
}
%end
%end

%group MGSwiftTrackMenuFactoryHooks
%hook MGSwiftTrackMenuFactory
- (id)contextMenuPresenterForTrackWithTrackURI:(id)uri trackName:(NSString *)title trackMetadata:(id)metadata playable:(BOOL)playable imageURL:(id)image artists:(NSArray *)artists albumName:(id)album albumURI:(id)albumURI viewURI:(id)viewURI contextSourceURI:(id)source metadataTitle:(id)subtitle logContext:(id)log senderView:(UIView *)sender options:(id)options actions:(NSArray *)actions {
    return %orig(uri,title,metadata,playable,image,artists,album,albumURI,viewURI,source,subtitle,log,sender,options,MGAddTrackEffects(actions,uri,title,artists,sender,NO));
}
%end
%end

%group MGSpotifyDockHooks
%hook MGSpotifyTabBarView
- (void)layoutSubviews { %orig; MGRefreshDock(((UIView *)self).window); }
%end
%end

%group MGSpotifyDockContainerHooks
%hook MGSpotifyTabBarContainer
- (void)viewDidLayoutSubviews { %orig; MGRefreshDock(((UIViewController *)self).view.window); }
%end
%end

%group MGFunkisHomeHooks
%hook MGFunkisHomeController
- (void)viewDidLayoutSubviews { %orig; MGMountVersionFooter(self); }
%end
%end

%group MangaGlassHooks
%hook UIViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    MGStyleHostController(self);
    MGMountVersionFooter(self);
    MGRefreshDock(self.view.window);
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
- (void)layoutSubviews {
    %orig;
    MGRefreshDock(self.window);
}
- (void)didMoveToWindow {
    %orig;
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
%end
%hook UICollectionView
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
%end
%hook UITableViewCell
- (void)layoutSubviews { %orig; MGUpdateOfflineRow(self); }
- (void)prepareForReuse { MGClearOfflineRow(self); %orig; }
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
%end
%hook UICollectionViewCell
- (void)layoutSubviews { %orig; MGUpdateOfflineRow(self); }
- (void)prepareForReuse { MGClearOfflineRow(self); %orig; }
- (void)didMoveToWindow {
    %orig;
    MGStyleHostListSurface(self);
}
%end
%hook UIWindow
- (void)resignKeyWindow {
    %orig;
    [objc_getAssociatedObject(self,&MGDockCoordinatorKey) schedule];
}
- (void)becomeKeyWindow {
    %orig;
    MGRefreshDock(self);
}
%end
%end
%ctor {
    @autoreleasepool {
        NSString *bundle=[NSBundle mainBundle].bundleIdentifier.lowercaseString;
        if ([bundle containsString:@"spotify"] || NSClassFromString(@"SPTNowPlayingViewController")) {
            %init(MangaGlassHooks);
            Class legacy=objc_getClass("SPTContextMenuPresenterFactoryImplementation");
            if (legacy) { %init(MGTrackMenuFactoryHooks); }
            Class menu=objc_getClass("_TtC37ContextMenu_PlatformLegacyAdapterImpl16PresenterFactory");
            if (menu) { %init(MGSwiftTrackMenuFactoryHooks, MGSwiftTrackMenuFactory=menu); }
            Class dock=objc_getClass("_TtC23NavigationUI_TabBarImpl10TabBarView");
            if (dock) { %init(MGSpotifyDockHooks, MGSpotifyTabBarView=dock); }
            Class container=objc_getClass("_TtC23NavigationUI_TabBarImpl15TabBarContainer");
            if (container) { %init(MGSpotifyDockContainerHooks, MGSpotifyTabBarContainer=container); }
            Class home=objc_getClass("_TtC19Home_FunkisPageImpl20FunkisViewController");
            if (home) { %init(MGFunkisHomeHooks, MGFunkisHomeController=home); }
        }
    }
}
