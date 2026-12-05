#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import "MGGlass.h"
#import "MGSettings.h"

NSString *MGInstalledBuildDisplay(void) {
    return @"MangaGlass 3.9.0 · sim";
}

#pragma mark - Runtime Swizzles (identical to Tweak.x)

static id (*orig_bundleObjForKey)(id, SEL, NSString *);
static id swiz_bundleObjForKey(id self, SEL _cmd, NSString *key) {
    if (self == NSBundle.mainBundle && [key isEqualToString:@"UIDesignRequiresCompatibility"] && [[MGSettings shared] flag:@"glass"]) {
        return @NO;
    }
    return orig_bundleObjForKey(self, _cmd, key);
}

static void (*orig_layerSetBg)(id, SEL, CGColorRef);
static void swiz_layerSetBg(CALayer *self, SEL _cmd, CGColorRef color) {
    if (color && MGShouldClearLayerColor(self, color)) {
        self.opaque = NO;
        orig_layerSetBg(self, _cmd, NULL);
        return;
    }
    orig_layerSetBg(self, _cmd, color);
}

static void (*orig_gradSetColors)(id, SEL, NSArray *);
static void swiz_gradSetColors(CAGradientLayer *self, SEL _cmd, NSArray *colors) {
    orig_gradSetColors(self, _cmd, MGFilterGradientColors(self, colors));
}

static void MGSwizzle(Class cls, SEL sel, IMP replacement, IMP *outOrig) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    *outOrig = method_getImplementation(m);
    method_setImplementation(m, replacement);
}

// Mirrors Tweak.x %ctor: runs BEFORE UIApplicationMain initializes UIKit.
__attribute__((constructor))
static void MGSimBootstrap(void) {
    @autoreleasepool {
        MGEnableLiquidGlassRuntime();
        MGSwizzle(NSBundle.class, @selector(objectForInfoDictionaryKey:), (IMP)swiz_bundleObjForKey, (IMP *)&orig_bundleObjForKey);
        MGSwizzle(CALayer.class, @selector(setBackgroundColor:), (IMP)swiz_layerSetBg, (IMP *)&orig_layerSetBg);
        MGSwizzle(CAGradientLayer.class, @selector(setColors:), (IMP)swiz_gradSetColors, (IMP *)&orig_gradSetColors);
    }
}

#pragma mark - Native iOS 26 Tab Bar (identical to Tweak.x)

@interface MGSimDockHostView : UIView
@end
@implementation MGSimDockHostView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

@interface MGSimSystemTabBar : UITabBar
@property (nonatomic) CGFloat platterSideMargin;
@end
@implementation MGSimSystemTabBar
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat m = self.platterSideMargin;
    if (m > 0 && (point.x < m || point.x > CGRectGetWidth(self.bounds) - m)) return nil;
    return [super hitTest:point withEvent:event];
}
@end

#pragma mark - Mock Spotify Now Playing Mini-Player Container

@interface SPTMockNowPlayingBarContainerViewController : UIViewController
@property (nonatomic, strong) UIView *paintedCard;
@end

@implementation SPTMockNowPlayingBarContainerViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
    // Spotify paints a dark/album-colored solid rectangle here.
    card.backgroundColor = [UIColor colorWithRed:0.12 green:0.12 blue:0.13 alpha:1.0];
    card.opaque = YES;
    self.paintedCard = card;
    [self.view addSubview:card];

    UIView *art = [[UIView alloc] initWithFrame:CGRectMake(12, 8, 40, 40)];
    CAGradientLayer *artGrad = [CAGradientLayer layer];
    artGrad.frame = art.bounds;
    artGrad.colors = @[(id)[UIColor colorWithRed:0.95 green:0.25 blue:0.35 alpha:1].CGColor,
                       (id)[UIColor colorWithRed:0.15 green:0.55 blue:0.95 alpha:1].CGColor];
    [art.layer addSublayer:artGrad];
    [card addSubview:art];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(64, 10, 200, 19)];
    title.text = @"All Of Me";
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    title.textColor = UIColor.whiteColor;
    [card addSubview:title];

    UILabel *artist = [[UILabel alloc] initWithFrame:CGRectMake(64, 29, 200, 16)];
    artist.text = @"Nao";
    artist.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
    artist.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    [card addSubview:artist];

    UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
    play.frame = CGRectMake(0, 0, 40, 56);
    play.tag = 101;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:18 weight:UIImageSymbolWeightBold];
    [play setImage:[UIImage systemImageNamed:@"play.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    play.tintColor = UIColor.whiteColor;
    [card addSubview:play];

    UIButton *next = [UIButton buttonWithType:UIButtonTypeSystem];
    next.frame = CGRectMake(0, 0, 40, 56);
    next.tag = 102;
    [next setImage:[UIImage systemImageNamed:@"forward.fill" withConfiguration:cfg] forState:UIControlStateNormal];
    next.tintColor = UIColor.whiteColor;
    [card addSubview:next];

    UIView *progress = [[UIView alloc] initWithFrame:CGRectMake(20, 53, 180, 2.5)];
    progress.backgroundColor = [UIColor colorWithWhite:1 alpha:0.45];
    [card addSubview:progress];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = CGRectGetWidth(self.view.bounds);
    self.paintedCard.frame = CGRectMake(21, 0, MAX(200, w - 42), 56);
    UIView *play = [self.paintedCard viewWithTag:101];
    UIView *next = [self.paintedCard viewWithTag:102];
    CGFloat cw = CGRectGetWidth(self.paintedCard.bounds);
    next.frame = CGRectMake(cw - 46, 0, 38, 56);
    play.frame = CGRectMake(cw - 84, 0, 38, 56);
    // Simulate Spotify repainting card dark on layout, then our hook styling it.
    self.paintedCard.backgroundColor = [UIColor colorWithRed:0.10 green:0.10 blue:0.11 alpha:1.0];
    MGStyleSpotifyMiniPlayerContainer(self);
}
@end

#pragma mark - Mock Spotify Library/Home Screen

@interface SPTMockRowCell : UICollectionViewCell
@property (nonatomic, strong) UIView *innerWrapper;
@property (nonatomic, strong) UIView *coverBox;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@end

@implementation SPTMockRowCell
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithRed:0.07 green:0.07 blue:0.07 alpha:1.0];
        self.opaque = YES;
        _innerWrapper = [[UIView alloc] initWithFrame:self.contentView.bounds];
        _innerWrapper.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _innerWrapper.backgroundColor = [UIColor colorWithRed:0.07 green:0.07 blue:0.07 alpha:1.0];
        _innerWrapper.opaque = YES;
        [self.contentView addSubview:_innerWrapper];

        _coverBox = [[UIView alloc] initWithFrame:CGRectMake(16, 8, 52, 52)];
        _coverBox.layer.cornerRadius = 8;
        _coverBox.clipsToBounds = YES;
        [_innerWrapper addSubview:_coverBox];

        _titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(80, 12, 240, 22)];
        _titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
        _titleLabel.textColor = UIColor.whiteColor;
        [_innerWrapper addSubview:_titleLabel];

        _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectMake(80, 36, 240, 18)];
        _subtitleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightRegular];
        _subtitleLabel.textColor = [UIColor colorWithWhite:1 alpha:0.7];
        [_innerWrapper addSubview:_subtitleLabel];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    // Simulate Spotify repainting recycled cells #121212 on scroll.
    self.innerWrapper.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    MGStyleHostListSurface(self);
}
@end

@interface SPTMockHomeViewController : UIViewController <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property (nonatomic, strong) UIView *libraryWrapper;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) UIView *stickyHeader;
@property (nonatomic, strong) CAGradientLayer *headerScrim;
@property (nonatomic, strong) SPTMockNowPlayingBarContainerViewController *miniVC;
@property (nonatomic, strong) MGSimDockHostView *dockHost;
@property (nonatomic, strong) MGSimSystemTabBar *mainTabBar;
@property (nonatomic, strong) MGSimSystemTabBar *searchTabBar;
@property (nonatomic, strong) NSArray<NSDictionary *> *tracks;
@end

@implementation SPTMockHomeViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    self.view.opaque = YES;

    self.tracks = @[
        @{@"t": @"Lucky Again", @"a": @"Lykke Li", @"c": [UIColor systemPinkColor]},
        @{@"t": @"Oooh", @"a": @"Kehlani", @"c": [UIColor systemOrangeColor]},
        @{@"t": @"WITH ME", @"a": @"John Summit & Julia Wolf", @"c": [UIColor systemTealColor]},
        @{@"t": @"All Of Me", @"a": @"Nao", @"c": [UIColor systemYellowColor]},
        @{@"t": @"Liked Songs", @"a": @"Playlist · 412 songs", @"c": [UIColor systemIndigoColor]},
        @{@"t": @"Late Night Drive", @"a": @"Playlist · 68 songs", @"c": [UIColor systemPurpleColor]},
        @{@"t": @"Midnight Tokyo", @"a": @"Playlist · 91 songs", @"c": [UIColor systemCyanColor]},
        @{@"t": @"Acoustic Chill", @"a": @"Playlist · 54 songs", @"c": [UIColor systemGreenColor]},
        @{@"t": @"Synthwave Hits", @"a": @"Playlist · 120 songs", @"c": [UIColor systemRedColor]},
        @{@"t": @"Focus Beats", @"a": @"Playlist · 85 songs", @"c": [UIColor systemBlueColor]},
        @{@"t": @"Weekend Mix", @"a": @"Playlist · 47 songs", @"c": [UIColor systemMintColor]},
        @{@"t": @"Throwbacks", @"a": @"Playlist · 210 songs", @"c": [UIColor systemYellowColor]},
    ];

    // Mock YourLibraryContentView wrapper painted #121212.
    self.libraryWrapper = [[UIView alloc] initWithFrame:self.view.bounds];
    self.libraryWrapper.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.libraryWrapper.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    self.libraryWrapper.opaque = YES;
    [self.view addSubview:self.libraryWrapper];

    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumLineSpacing = 2;
    self.collectionView = [[UICollectionView alloc] initWithFrame:self.view.bounds collectionViewLayout:layout];
    self.collectionView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.collectionView.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    self.collectionView.opaque = YES;
    self.collectionView.contentInset = UIEdgeInsetsMake(108, 0, 180, 0);
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerClass:SPTMockRowCell.class forCellWithReuseIdentifier:@"row"];
    [self.libraryWrapper addSubview:self.collectionView];

    // Sticky top header (like YourLibraryHeaderView) with dark gradient scrim.
    self.stickyHeader = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 400, 114)];
    self.stickyHeader.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:0.95];
    self.stickyHeader.opaque = YES;
    self.headerScrim = [CAGradientLayer layer];
    self.headerScrim.frame = self.stickyHeader.bounds;
    self.headerScrim.colors = @[(id)[UIColor colorWithWhite:0 alpha:0.92].CGColor,
                                (id)[UIColor colorWithWhite:0 alpha:0.75].CGColor,
                                (id)[UIColor colorWithWhite:0 alpha:0.0].CGColor];
    [self.stickyHeader.layer addSublayer:self.headerScrim];

    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(20, 62, 260, 34)];
    hdr.text = @"Your Library";
    hdr.font = [UIFont systemFontOfSize:28 weight:UIFontWeightBold];
    hdr.textColor = UIColor.whiteColor;
    [self.stickyHeader addSubview:hdr];
    [self.view addSubview:self.stickyHeader];

    // Mock Spotify Mini-Player Container VC.
    self.miniVC = [SPTMockNowPlayingBarContainerViewController new];
    [self addChildViewController:self.miniVC];
    [self.view addSubview:self.miniVC.view];
    [self.miniVC didMoveToParentViewController:self];

    // Native iOS 26 UITabBar Dock + separate circular Search UITabBar.
    self.dockHost = [[MGSimDockHostView alloc] initWithFrame:CGRectZero];
    self.dockHost.accessibilityIdentifier = @"mg.dockHost";
    self.dockHost.backgroundColor = UIColor.clearColor;
    self.dockHost.clipsToBounds = NO;

    self.mainTabBar = [[MGSimSystemTabBar alloc] initWithFrame:CGRectZero];
    self.mainTabBar.accessibilityIdentifier = @"mg.systemTabBar";
    self.mainTabBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.mainTabBar.tintColor = MGAccentColor();

    self.searchTabBar = [[MGSimSystemTabBar alloc] initWithFrame:CGRectZero];
    self.searchTabBar.accessibilityIdentifier = @"mg.searchTabBar";
    self.searchTabBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.searchTabBar.tintColor = MGAccentColor();

    [self.dockHost addSubview:self.mainTabBar];
    [self.dockHost addSubview:self.searchTabBar];
    [self.view addSubview:self.dockHost];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    MGUpdateWindowWallpaper(self.view.window);
    MGStyleHostController(self);
    MGStyleHostListSurface(self.collectionView);
    MGSetDockDiagnostics(MGUseNativeLiquidGlass() ? @"Native UITabBar" : @"Fallback");
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    CGFloat w = CGRectGetWidth(b), h = CGRectGetHeight(b);
    UIEdgeInsets safe = self.view.safeAreaInsets;

    self.stickyHeader.frame = CGRectMake(0, 0, w, safe.top + 56);
    self.headerScrim.frame = self.stickyHeader.bounds;

    CGFloat fitH = [self.mainTabBar sizeThatFits:CGSizeMake(w, 49)].height;
    CGFloat hostH = (fitH >= 62 && fitH <= 120) ? fitH : MAX(83, 62 + safe.bottom);
    CGFloat hostY = h - hostH;
    self.dockHost.frame = CGRectMake(0, hostY, w, hostH);

    static const CGFloat kPlatterInset = 21.0, kCircleW = 62.0, kPlatterGap = 12.0;
    CGFloat searchW = kCircleW + 2 * kPlatterInset;
    CGFloat mainW = MAX(140, w - searchW + 2 * kPlatterInset - kPlatterGap);
    self.mainTabBar.frame = CGRectMake(0, 0, mainW, hostH);
    self.mainTabBar.platterSideMargin = 16.0;
    self.searchTabBar.frame = CGRectMake(w - searchW, 0, searchW, hostH);
    self.searchTabBar.platterSideMargin = 16.0;

    [self.dockHost layoutIfNeeded];
    if (!self.mainTabBar.items.count) {
        UITabBarItem *home = [[UITabBarItem alloc] initWithTitle:@"Home" image:[UIImage systemImageNamed:@"house"] selectedImage:[UIImage systemImageNamed:@"house.fill"]];
        UITabBarItem *lib = [[UITabBarItem alloc] initWithTitle:@"Library" image:[UIImage systemImageNamed:@"books.vertical"] selectedImage:[UIImage systemImageNamed:@"books.vertical.fill"]];
        UITabBarItem *ms = [[UITabBarItem alloc] initWithTitle:@"M&S" image:[UIImage systemImageNamed:@"square.grid.2x2"] selectedImage:[UIImage systemImageNamed:@"square.grid.2x2.fill"]];
        [self.mainTabBar setItems:@[home, lib, ms] animated:NO];
        self.mainTabBar.selectedItem = lib;

        UITabBarItem *search = [[UITabBarItem alloc] initWithTitle:nil image:[UIImage systemImageNamed:@"magnifyingglass"] selectedImage:[UIImage systemImageNamed:@"magnifyingglass"]];
        [self.searchTabBar setItems:@[search] animated:NO];
    }

    self.miniVC.view.frame = CGRectMake(0, hostY - 56 - 10, w, 56);
    MGStyleHostControllerLayout(self);
}

- (void)simulateScrollAndRepaint {
    [self.collectionView setContentOffset:CGPointMake(0, 220) animated:NO];
    // Simulate Spotify actively repainting the sticky header & scrim black while scrolling!
    self.stickyHeader.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    self.headerScrim.colors = @[(id)[UIColor colorWithWhite:0 alpha:0.95].CGColor,
                                (id)[UIColor colorWithWhite:0 alpha:0.80].CGColor,
                                (id)[UIColor colorWithWhite:0 alpha:0.0].CGColor];
    self.libraryWrapper.backgroundColor = [UIColor colorWithRed:0.071 green:0.071 blue:0.071 alpha:1.0];
    self.miniVC.paintedCard.backgroundColor = [UIColor colorWithRed:0.18 green:0.12 blue:0.08 alpha:1.0];
    [self.collectionView layoutIfNeeded];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    (void)collectionView; (void)section;
    return (NSInteger)self.tracks.count;
}

- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    SPTMockRowCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"row" forIndexPath:indexPath];
    NSDictionary *item = self.tracks[(NSUInteger)indexPath.item];
    cell.titleLabel.text = item[@"t"];
    cell.subtitleLabel.text = item[@"a"];
    cell.coverBox.backgroundColor = item[@"c"];
    return cell;
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    (void)collectionViewLayout; (void)indexPath;
    return CGSizeMake(CGRectGetWidth(collectionView.bounds), 68);
}

@end

#pragma mark - Scene & App Delegate

static NSData *MGMakeVibrantWallpaperJPEG(void) {
    CGSize sz = CGSizeMake(1179, 2556);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[
            (id)[UIColor colorWithRed:0.10 green:0.14 blue:0.42 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0.65 green:0.18 blue:0.52 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0.96 green:0.52 blue:0.20 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0.14 green:0.72 blue:0.62 alpha:1].CGColor,
        ];
        CGFloat locs[] = {0.0, 0.36, 0.70, 1.0};
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
        CGContextDrawLinearGradient(ctx.CGContext, g, CGPointMake(0, 0), CGPointMake(sz.width, sz.height), 0);
        CGGradientRelease(g);
        // Add bright bokeh circles so Liquid Glass refraction/distortion is unmistakably visible!
        [[UIColor colorWithRed:1.0 green:0.88 blue:0.25 alpha:0.55] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(620, 1750, 480, 480)] fill];
        [[UIColor colorWithRed:0.25 green:0.90 blue:1.0 alpha:0.45] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(80, 1950, 460, 460)] fill];
        [[UIColor colorWithRed:1.0 green:0.35 blue:0.65 alpha:0.45] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(260, 260, 560, 560)] fill];
        CGColorSpaceRelease(cs);
    }];
    return UIImageJPEGRepresentation(img, 0.9);
}

static BOOL MGViewTreeHasClassContaining(UIView *root, NSString *substr) {
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    for (NSUInteger i = 0; i < q.count && i < 200; i++) {
        UIView *v = q[i];
        if ([NSStringFromClass(v.class) containsString:substr]) return YES;
        if (q.count < 200) [q addObjectsFromArray:v.subviews];
    }
    return NO;
}

@interface MGSimSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) SPTMockHomeViewController *homeVC;
@property (nonatomic) BOOL sequenceStarted;
@end

@implementation MGSimSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
    (void)session; (void)connectionOptions;
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindowScene *ws = (UIWindowScene *)scene;

    // Install vibrant custom background photo (dim = 28% so refraction pops clearly).
    NSError *err = nil;
    MGSaveCustomBackgroundFromData(MGMakeVibrantWallpaperJPEG(), &err);
    [[MGSettings shared] setValue:@0.28 forPreference:@"backgroundDim"];

    self.window = [[UIWindow alloc] initWithWindowScene:ws];
    self.homeVC = [SPTMockHomeViewController new];
    self.window.rootViewController = self.homeVC;
    [self.window makeKeyAndVisible];
    MGUpdateWindowWallpaper(self.window);
}

- (void)sceneDidBecomeActive:(UIScene *)scene {
    (void)scene;
    if (self.sequenceStarted) return;
    self.sequenceStarted = YES;

    NSString *outDir = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    if (!outDir.length) return;
    [NSFileManager.defaultManager createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];

    void (^writeMarker)(NSString *) = ^(NSString *name) {
        [@"ok" writeToFile:[outDir stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    };
    void (^waitForDone)(NSString *, void (^)(void)) = ^(NSString *name, void (^then)(void)) {
        NSString *path = [outDir stringByAppendingPathComponent:name];
        __block void (^poll)(void);
        __weak __block void (^weakPoll)(void);
        poll = ^{
            if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
                then();
                return;
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), weakPoll);
        };
        weakPoll = poll;
        poll();
    };

    // Stage 1: Initial Liquid Glass Home + Capsule Mini-Player + Native iOS 26 UITabBar.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        writeMarker(@"stage1.ready");
        waitForDone(@"stage1.done", ^{
            // Stage 2: Scroll down & trigger Spotify's dynamic black header/cell/mini-player repaints.
            [self.homeVC simulateScrollAndRepaint];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIView *miniGlass = nil;
                for (UIView *sub in self.homeVC.miniVC.view.subviews) {
                    if ([sub.accessibilityIdentifier isEqualToString:@"mg.spotifyMiniGlass"]) miniGlass = sub;
                }
                UIVisualEffectView *miniVev = [miniGlass isKindOfClass:UIVisualEffectView.class] ? (UIVisualEffectView *)miniGlass : nil;
                UICollectionViewCell *anyCell = self.homeVC.collectionView.visibleCells.firstObject;
                SPTMockRowCell *rowCell = [anyCell isKindOfClass:SPTMockRowCell.class] ? (SPTMockRowCell *)anyCell : nil;

                NSDictionary *report = @{
                    @"iosVersion": UIDevice.currentDevice.systemVersion ?: @"",
                    @"plistPatched": @(MGLiquidGlassPlistPatched()),
                    @"infoPlistValue": [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIDesignRequiresCompatibility"] ?: @"nil",
                    @"useNativeLiquidGlass": @(MGUseNativeLiquidGlass()),
                    @"diagnostics": MGGlassDiagnosticsSummary(),
                    @"mainTabBarFrame": NSStringFromCGRect(self.homeVC.mainTabBar.frame),
                    @"searchTabBarFrame": NSStringFromCGRect(self.homeVC.searchTabBar.frame),
                    @"mainTabBarHasPlatter": @(MGViewTreeHasClassContaining(self.homeVC.mainTabBar, @"Platter") || MGViewTreeHasClassContaining(self.homeVC.mainTabBar, @"Glass") || MGViewTreeHasClassContaining(self.homeVC.mainTabBar, @"Liquid")),
                    @"miniGlassEffectClass": miniVev.effect ? NSStringFromClass(miniVev.effect.class) : @"nil",
                    @"miniGlassFrame": miniVev ? NSStringFromCGRect(miniVev.frame) : @"nil",
                    @"miniCardLayerBgIsNull": @(self.homeVC.miniVC.paintedCard.layer.backgroundColor == NULL),
                    @"scrolledHeaderLayerBgIsNull": @(self.homeVC.stickyHeader.layer.backgroundColor == NULL),
                    @"libraryWrapperLayerBgIsNull": @(self.homeVC.libraryWrapper.layer.backgroundColor == NULL),
                    @"libraryCellLayerBgIsNull": @(rowCell ? (rowCell.innerWrapper.layer.backgroundColor == NULL) : NO),
                };
                NSData *json = [NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingPrettyPrinted error:nil];
                [json writeToFile:[outDir stringByAppendingPathComponent:@"report.json"] atomically:YES];
                writeMarker(@"stage2.ready");

                waitForDone(@"stage2.done", ^{
                    // Stage 3: Present MangaGlass Settings to verify live diagnostics UI.
                    MGSettingsViewController *settings = [[MGSettingsViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
                    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:settings];
                    MGConfigureNavigationAppearance(nav);
                    [self.homeVC presentViewController:nav animated:NO completion:^{
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                            writeMarker(@"stage3.ready");
                        });
                    }];
                });
            });
        });
    });
}
@end

@interface MGSimAppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation MGSimAppDelegate
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)connectingSceneSession options:(UISceneConnectionOptions *)options {
    (void)application; (void)options;
    return [[UISceneConfiguration alloc] initWithName:@"Default Configuration" sessionRole:connectingSceneSession.role];
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(MGSimAppDelegate.class));
    }
}
