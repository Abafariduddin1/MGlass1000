#import "MGGlass.h"
#import "MGSettings.h"
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <math.h>
#include <stdatomic.h>

static char MGStateKey, MGEffectKey, MGBarKey, MGStyledKey, MGLayoutStampKey, MGWallpaperViewKey;
static char MGMiniGlassKey, MGMiniCardKey, MGMiniRootKey, MGGradientOpacityKey;
static NSHashTable<UIView *> *MGViews, *MGRoots, *MGBars, *MGMiniPlayers;
static NSHashTable<UIViewController *> *MGMiniContainers;
static NSHashTable<CALayer *> *MGGradients;
static NSHashTable<UIViewController *> *MGControllers;
static NSHashTable<UIWindow *> *MGWindows;
static NSUInteger MGThemeGeneration = 1;

static UIImage *MGWallpaperCache = nil;
static BOOL MGWallpaperChecked = NO;
static atomic_bool MGHasWallpaperAtomic = false;
static BOOL MGPlistPatchedFlag = NO;
static __weak UIView *MGMiniActiveRoot = nil;
static NSString *MGDockDiagStatus = @"Pending";
static NSString *MGMiniDiagStatus = @"Waiting";

@interface MGVisualState : NSObject
@property (nonatomic, strong) UIColor *background, *tint, *text, *border;
@property (nonatomic) CGFloat radius, borderWidth;
@property (nonatomic) BOOL opaque;
@property (nonatomic, strong) id configuration;
@property (nonatomic) BOOL ownsButtonConfiguration;
@property (nonatomic) BOOL hostBackgroundConfiguration;
@property (nonatomic) NSUInteger generation;
@end
@implementation MGVisualState
@end

@interface MGBarState : NSObject
@property (nonatomic, strong) id standard, compact, edge, compactEdge;
@property (nonatomic, strong) UIColor *tint;
@end
@implementation MGBarState
@end

@interface MGWallpaperView : UIView
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIView *dimView;
- (void)applyImage:(UIImage *)image dim:(CGFloat)dim;
@end

@implementation MGWallpaperView
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.accessibilityIdentifier = @"mg.wallpaper";
        self.userInteractionEnabled = NO;
        self.accessibilityElementsHidden = YES;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.clipsToBounds = YES;

        _imageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        _imageView.userInteractionEnabled = NO;

        _dimView = [[UIView alloc] initWithFrame:self.bounds];
        _dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _dimView.userInteractionEnabled = NO;

        [self addSubview:_imageView];
        [self addSubview:_dimView];
    }
    return self;
}
- (void)applyImage:(UIImage *)image dim:(CGFloat)dim {
    _imageView.image = image;
    CGFloat clamped = MIN(0.85, MAX(0.0, dim));
    _dimView.backgroundColor = [MGBackgroundColor() colorWithAlphaComponent:clamped];
}
@end

static BOOL MGLowPowerMode(void) {
    return NSProcessInfo.processInfo.isLowPowerModeEnabled;
}
static BOOL MGGlassEnabled(void) {
    return [[MGSettings shared] flag:@"glass"] && !UIAccessibilityIsReduceTransparencyEnabled();
}
static BOOL MGLightTheme(void) {
    CGFloat r = 0, g = 0, b = 0;
    [MGBackgroundColor() getRed:&r green:&g blue:&b alpha:NULL];
    return r * .2126 + g * .7152 + b * .0722 > .55;
}
static UIBlurEffect *MGMaterial(void) {
    return [UIBlurEffect effectWithStyle:MGLightTheme() ? UIBlurEffectStyleSystemThinMaterialLight : UIBlurEffectStyleSystemThinMaterialDark];
}

BOOL MGEnableLiquidGlassRuntime(void) {
    BOOL glassOn = [[MGSettings shared] flag:@"glass"];
    if (@available(iOS 26.0, *)) {
        if (glassOn) {
            @try {
                id info = (__bridge id)CFBundleGetInfoDictionary(CFBundleGetMainBundle());
                if ([info isKindOfClass:NSMutableDictionary.class]) {
                    [(NSMutableDictionary *)info setObject:@NO forKey:@"UIDesignRequiresCompatibility"];
                }
                id val = [NSBundle.mainBundle objectForInfoDictionaryKey:@"UIDesignRequiresCompatibility"];
                MGPlistPatchedFlag = (val && [val respondsToSelector:@selector(boolValue)] && ![val boolValue]);
            } @catch (__unused NSException *ex) {
                MGPlistPatchedFlag = NO;
            }
            NSUserDefaults *std = NSUserDefaults.standardUserDefaults;
            [std setBool:YES forKey:@"LiquidGlassOverride"];
            [std setBool:YES forKey:@"com.apple.SwiftUI.IgnoreSolariumOptOut"];
        } else {
            NSUserDefaults *std = NSUserDefaults.standardUserDefaults;
            [std removeObjectForKey:@"LiquidGlassOverride"];
            [std removeObjectForKey:@"com.apple.SwiftUI.IgnoreSolariumOptOut"];
        }
    }
    return MGPlistPatchedFlag;
}

BOOL MGLiquidGlassPlistPatched(void) {
    return MGPlistPatchedFlag;
}

void MGSetDockDiagnostics(NSString *status) {
    if (status.length) MGDockDiagStatus = [status copy];
}

void MGSetMiniPlayerDiagnostics(NSString *status) {
    if (status.length) MGMiniDiagStatus = [status copy];
}

NSString *MGGlassDiagnosticsSummary(void) {
    BOOL native = MGUseNativeLiquidGlass();
    BOOL lowPower = MGLowPowerMode();
    BOOL reduceTrans = UIAccessibilityIsReduceTransparencyEnabled();
    BOOL glassPref = [[MGSettings shared] flag:@"glass"];
    NSString *pref = [[MGSettings shared] text:@"glassStyle"];
    NSString *mat = [pref isEqualToString:@"clear"] ? @"Clear" : @"Adaptive";
    NSString *mode = native ? [NSString stringWithFormat:@"Native UIGlassEffect (%@)", mat]
        : !glassPref ? @"Off (Settings)"
        : reduceTrans ? @"Fallback (Reduce Transparency)"
        : lowPower ? @"Fallback (Low Power Mode)"
        : @"Fallback (iOS < 26)";
    return [NSString stringWithFormat:@"Status: %@ · Plist: %@ · Dock: %@ · Mini: %@",
            mode, MGPlistPatchedFlag ? @"Active" : @"Hooked", MGDockDiagStatus, MGMiniDiagStatus];
}

BOOL MGUseNativeLiquidGlass(void) {
    if (!MGGlassEnabled() || MGLowPowerMode()) return NO;
    if (@available(iOS 26.0, *)) {
        return NSClassFromString(@"UIGlassEffect") != nil;
    }
    return NO;
}

static UIVisualEffect *MGMakeNativeGlassEffect(NSInteger style, BOOL interactive) {
    if (@available(iOS 26.0, *)) {
        Class type = NSClassFromString(@"UIGlassEffect");
        if (!type) return nil;
        id effect = nil;
        SEL factory = NSSelectorFromString(@"effectWithStyle:");
        if ([type respondsToSelector:factory]) {
            effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(type, factory, style);
        }
        if (!effect) effect = [type new];
        if (effect) {
            SEL setInteractive = NSSelectorFromString(@"setInteractive:");
            if ([effect respondsToSelector:setInteractive]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, setInteractive, interactive);
            }
            SEL setTint = NSSelectorFromString(@"setTintColor:");
            if ([effect respondsToSelector:setTint]) {
                ((void (*)(id, SEL, UIColor *))objc_msgSend)(effect, setTint, nil);
            }
            return effect;
        }
    }
    return nil;
}

UIVisualEffect *MGGlassEffectInteractive(BOOL interactive) {
    if (!MGGlassEnabled() || MGLowPowerMode()) return nil;
    NSString *pref = [[MGSettings shared] text:@"glassStyle"];
    // UIGlassEffectStyleRegular (0) is Apple Music's bright adaptive Liquid Glass;
    // UIGlassEffectStyleClear (1) is ultra-clear pass-through.
    NSInteger style = [pref isEqualToString:@"clear"] ? 1 : 0;
    UIVisualEffect *native = MGMakeNativeGlassEffect(style, interactive);
    return native ?: MGMaterial();
}

UIVisualEffect *MGGlassEffect(void) {
    return MGGlassEffectInteractive(NO);
}

UIVisualEffect *MGGlassContainerEffect(CGFloat spacing) {
    if (!MGUseNativeLiquidGlass()) return nil;
    if (@available(iOS 26.0, *)) {
        Class cls = NSClassFromString(@"UIGlassContainerEffect");
        if (cls) {
            id effect = [cls new];
            SEL setSpacing = NSSelectorFromString(@"setSpacing:");
            if (effect && [effect respondsToSelector:setSpacing]) {
                ((void (*)(id, SEL, CGFloat))objc_msgSend)(effect, setSpacing, spacing);
            }
            return effect;
        }
    }
    return nil;
}

static BOOL MGApplyCornerConfiguration(UIView *view, CGFloat radius, BOOL capsule) {
    if (@available(iOS 26.0, *)) {
        SEL setCornerCfg = NSSelectorFromString(@"setCornerConfiguration:");
        Class cfgCls = NSClassFromString(@"UICornerConfiguration");
        if (!cfgCls || ![view respondsToSelector:setCornerCfg]) return NO;
        id cfg = nil;
        if (capsule) {
            SEL capSel = NSSelectorFromString(@"capsuleConfiguration");
            if ([cfgCls respondsToSelector:capSel]) {
                cfg = ((id (*)(id, SEL))objc_msgSend)(cfgCls, capSel);
            }
        } else {
            Class radCls = NSClassFromString(@"UICornerRadius");
            SEL fixedSel = NSSelectorFromString(@"fixedRadius:");
            SEL uniformSel = NSSelectorFromString(@"configurationWithUniformRadius:");
            if (radCls && [radCls respondsToSelector:fixedSel] && [cfgCls respondsToSelector:uniformSel]) {
                id rad = ((id (*)(id, SEL, CGFloat))objc_msgSend)(radCls, fixedSel, radius);
                if (rad) cfg = ((id (*)(id, SEL, id))objc_msgSend)(cfgCls, uniformSel, rad);
            }
        }
        if (cfg) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, setCornerCfg, cfg);
            return YES;
        }
    }
    return NO;
}

static void MGClearEffectSafely(UIVisualEffectView *surface) {
    // Work around iOS 26 bug where setting effect = nil directly from a UIGlassEffect leaves glass stuck.
    if (surface.effect && [NSStringFromClass(surface.effect.class) containsString:@"Glass"]) {
        surface.effect = MGMaterial();
    }
    surface.effect = nil;
}

UIVisualEffectView *MGCreateGlassView(CGFloat radius, BOOL capsule, BOOL interactive) {
    UIVisualEffect *initial = MGUseNativeLiquidGlass() ? MGGlassEffectInteractive(interactive) : nil;
    UIVisualEffectView *surface = [[UIVisualEffectView alloc] initWithEffect:initial];
    MGStyleGlassSurface(surface, radius, capsule, interactive);
    return surface;
}

void MGStyleGlassSurface(UIVisualEffectView *surface, CGFloat radius, BOOL capsule, BOOL interactive) {
    if (!surface) return;
    surface.overrideUserInterfaceStyle = MGLightTheme() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    if (MGUseNativeLiquidGlass()) {
        // Real iOS 26 Liquid Glass: do NOT set clipsToBounds, manual borders, or
        // opaque contentView washes, which flatten the refractive specular edge.
        surface.effect = MGGlassEffectInteractive(interactive);
        surface.backgroundColor = UIColor.clearColor;
        surface.contentView.backgroundColor = UIColor.clearColor;
        surface.layer.borderWidth = 0;
        surface.layer.borderColor = NULL;
        surface.clipsToBounds = NO;
        surface.layer.cornerRadius = 0;
        if (!MGApplyCornerConfiguration(surface, radius, capsule)) {
            surface.layer.cornerCurve = kCACornerCurveContinuous;
            surface.layer.cornerRadius = radius;
        }
        return;
    }

    // Low Power Mode, Reduce Transparency, Glass OFF, or iOS < 26 fallback.
    BOOL glassOn = MGGlassEnabled();
    BOOL lowPower = MGLowPowerMode();
    if (glassOn && !lowPower) {
        surface.effect = MGMaterial();
        surface.contentView.backgroundColor = [UIColor.whiteColor colorWithAlphaComponent:0.07];
        surface.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.22].CGColor;
    } else {
        MGClearEffectSafely(surface);
        CGFloat bgAlpha = (glassOn && lowPower) ? 0.86 : 0.96;
        surface.contentView.backgroundColor = [MGBackgroundColor() colorWithAlphaComponent:bgAlpha];
        surface.layer.borderColor = [MGTextColor() colorWithAlphaComponent:0.20].CGColor;
    }
    surface.backgroundColor = UIColor.clearColor;
    surface.clipsToBounds = YES;
    surface.layer.cornerCurve = kCACornerCurveContinuous;
    surface.layer.cornerRadius = radius;
    surface.layer.borderWidth = 0.5;
    MGApplyCornerConfiguration(surface, radius, capsule);
}

UIView *MGCreateLiquidLensView(UIView *container, UIColor *restingColor, BOOL *outNativeLens) {
    if (outNativeLens) *outNativeLens = NO;
    if (MGUseNativeLiquidGlass()) {
        @try {
            Class lensCls = NSClassFromString(@"_UILiquidLensView");
            SEL initSel = NSSelectorFromString(@"initWithRestingBackground:");
            if (lensCls && [lensCls instancesRespondToSelector:initSel]) {
                UIView *resting = [UIView new];
                resting.backgroundColor = restingColor ?: [MGTextColor() colorWithAlphaComponent:0.15];
                resting.userInteractionEnabled = NO;
                id alloced = [lensCls alloc];
                UIView *lens = ((id (*)(id, SEL, id))objc_msgSend)(alloced, initSel, resting);
                if ([lens isKindOfClass:UIView.class]) {
                    lens.userInteractionEnabled = NO;
                    SEL setContainer = NSSelectorFromString(@"setLiftedContainerView:");
                    if (container && [lens respondsToSelector:setContainer]) {
                        ((void (*)(id, SEL, id))objc_msgSend)(lens, setContainer, container);
                    }
                    SEL setStyle = NSSelectorFromString(@"setStyle:");
                    if ([lens respondsToSelector:setStyle]) {
                        ((void (*)(id, SEL, int32_t))objc_msgSend)(lens, setStyle, 1);
                    }
                    SEL setWarps = NSSelectorFromString(@"setWarpsContentBelow:");
                    if ([lens respondsToSelector:setWarps]) {
                        ((void (*)(id, SEL, BOOL))objc_msgSend)(lens, setWarps, YES);
                    }
                    SEL setRestColor = NSSelectorFromString(@"setRestingBackgroundColor:");
                    if ([lens respondsToSelector:setRestColor]) {
                        ((void (*)(id, SEL, id))objc_msgSend)(lens, setRestColor, resting.backgroundColor);
                    }
                    if (outNativeLens) *outNativeLens = YES;
                    return lens;
                }
            }
        } @catch (__unused NSException *ex) {
        }
    }

    UIVisualEffectView *fallback = [[UIVisualEffectView alloc] initWithEffect:nil];
    fallback.userInteractionEnabled = NO;
    fallback.backgroundColor = UIColor.clearColor;
    fallback.contentView.backgroundColor = restingColor ?: [MGTextColor() colorWithAlphaComponent:0.16];
    fallback.layer.cornerCurve = kCACornerCurveContinuous;
    fallback.clipsToBounds = YES;
    return fallback;
}

void MGSetLiquidLensLifted(UIView *lens, BOOL nativeLens, BOOL lifted, BOOL animated, void (^alongside)(void)) {
    if (!lens) return;
    if (nativeLens) {
        SEL liftSel = NSSelectorFromString(@"setLifted:animated:alongsideAnimations:completion:");
        if ([lens respondsToSelector:liftSel]) {
            @try {
                void (^block)(void) = alongside ?: ^{};
                ((void (*)(id, SEL, BOOL, BOOL, id, id))objc_msgSend)(lens, liftSel, lifted, animated, block, nil);
                return;
            } @catch (__unused NSException *ex) {
            }
        }
    }
    UIVisualEffectView *vev = [lens isKindOfClass:UIVisualEffectView.class] ? (UIVisualEffectView *)lens : nil;
    void (^apply)(void) = ^{
        if (vev) {
            if (lifted && MGUseNativeLiquidGlass()) {
                vev.effect = MGMakeNativeGlassEffect(1, YES);
                vev.clipsToBounds = NO;
                vev.contentView.backgroundColor = [UIColor.whiteColor colorWithAlphaComponent:0.10];
                MGApplyCornerConfiguration(vev, CGRectGetHeight(vev.bounds) / 2, YES);
            } else {
                MGClearEffectSafely(vev);
                vev.clipsToBounds = YES;
                vev.layer.cornerRadius = CGRectGetHeight(vev.bounds) / 2;
                vev.contentView.backgroundColor = [MGTextColor() colorWithAlphaComponent:lifted ? 0.24 : 0.15];
            }
        }
        if (alongside) alongside();
    };
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        [UIView animateWithDuration:lifted ? 0.26 : 0.34 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.3 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:apply completion:nil];
    } else {
        apply();
    }
}

void MGUpdateLiquidLensRestingColor(UIView *lens, BOOL nativeLens, UIColor *color) {
    if (!lens || !color) return;
    if (nativeLens) {
        SEL setRestColor = NSSelectorFromString(@"setRestingBackgroundColor:");
        if ([lens respondsToSelector:setRestColor]) {
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(lens, setRestColor, color);
                return;
            } @catch (__unused NSException *ex) {
            }
        }
    }
    if ([lens isKindOfClass:UIVisualEffectView.class]) {
        UIVisualEffectView *vev = (UIVisualEffectView *)lens;
        if (!vev.effect) vev.contentView.backgroundColor = color;
    } else {
        lens.backgroundColor = color;
    }
}

#pragma mark - Custom Background Wallpaper

static NSURL *MGBackgroundFileURL(void) {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    return [[support URLByAppendingPathComponent:@"MangaGlass" isDirectory:YES] URLByAppendingPathComponent:@"background.jpg"];
}

UIImage *MGCustomBackgroundImage(void) {
    if (!MGWallpaperChecked) {
        MGWallpaperChecked = YES;
        NSURL *url = MGBackgroundFileURL();
        if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) {
            MGWallpaperCache = [UIImage imageWithContentsOfFile:url.path];
        }
        atomic_store_explicit(&MGHasWallpaperAtomic, MGWallpaperCache != nil, memory_order_relaxed);
    }
    return MGWallpaperCache;
}

BOOL MGHasCustomBackground(void) {
    if (!MGWallpaperChecked && NSThread.isMainThread) {
        (void)MGCustomBackgroundImage();
    }
    return atomic_load_explicit(&MGHasWallpaperAtomic, memory_order_relaxed);
}

BOOL MGSaveCustomBackgroundFromData(NSData *data, NSError **error) {
    if (!data.length) {
        if (error) *error = [NSError errorWithDomain:@"MangaGlass.Wallpaper" code:1 userInfo:@{NSLocalizedDescriptionKey:@"No image data was received."}];
        return NO;
    }
    // Downsample once using ImageIO to screen resolution so 48 MP photos never spike RAM.
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!source) {
        if (error) *error = [NSError errorWithDomain:@"MangaGlass.Wallpaper" code:2 userInfo:@{NSLocalizedDescriptionKey:@"Could not decode the selected image."}];
        return NO;
    }
    __block CGFloat maxPixel = 2560;
    void (^measureScreen)(void) = ^{
        UIScreen *screen = nil;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:UIWindowScene.class]) {
                screen = ((UIWindowScene *)scene).screen;
                if (scene.activationState == UISceneActivationStateForegroundActive) break;
            }
        }
        if (screen) {
            CGFloat longest = MAX(screen.bounds.size.width, screen.bounds.size.height);
            CGFloat px = ceil(longest * MAX(1.0, screen.scale));
            if (px >= 640 && px <= 3000) maxPixel = px;
        }
    };
    if (NSThread.isMainThread) measureScreen();
    else dispatch_sync(dispatch_get_main_queue(), measureScreen);

    NSDictionary *options = @{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
        (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceShouldCacheImmediately: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @((NSInteger)maxPixel),
    };
    CGImageRef cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!cgImg) {
        if (error) *error = [NSError errorWithDomain:@"MangaGlass.Wallpaper" code:3 userInfo:@{NSLocalizedDescriptionKey:@"Could not resize the selected image."}];
        return NO;
    }
    UIImage *resized = [UIImage imageWithCGImage:cgImg];
    CGImageRelease(cgImg);
    NSData *jpeg = UIImageJPEGRepresentation(resized, 0.85);
    if (!jpeg.length) {
        if (error) *error = [NSError errorWithDomain:@"MangaGlass.Wallpaper" code:4 userInfo:@{NSLocalizedDescriptionKey:@"Could not encode the background image."}];
        return NO;
    }
    NSURL *url = MGBackgroundFileURL();
    if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]) {
        return NO;
    }
    if (![jpeg writeToURL:url options:NSDataWritingAtomic error:error]) {
        return NO;
    }
    void (^commit)(void) = ^{
        MGWallpaperCache = resized;
        MGWallpaperChecked = YES;
        atomic_store_explicit(&MGHasWallpaperAtomic, true, memory_order_relaxed);
        [[MGSettings shared] setValue:@(CACurrentMediaTime()) forPreference:@"backgroundImage"];
    };
    if (NSThread.isMainThread) commit();
    else dispatch_async(dispatch_get_main_queue(), commit);
    return YES;
}

void MGRemoveCustomBackground(void) {
    [NSFileManager.defaultManager removeItemAtURL:MGBackgroundFileURL() error:NULL];
    void (^commit)(void) = ^{
        MGWallpaperCache = nil;
        MGWallpaperChecked = YES;
        atomic_store_explicit(&MGHasWallpaperAtomic, false, memory_order_relaxed);
        [[MGSettings shared] setValue:@"" forPreference:@"backgroundImage"];
    };
    if (NSThread.isMainThread) commit();
    else dispatch_async(dispatch_get_main_queue(), commit);
}

void MGUpdateWindowWallpaper(UIWindow *window) {
    if (!window || !NSThread.isMainThread || window.windowLevel != UIWindowLevelNormal) return;
    MGStartGlassObservers();
    [MGWindows addObject:window];
    UIImage *image = MGCustomBackgroundImage();
    MGWallpaperView *view = objc_getAssociatedObject(window, &MGWallpaperViewKey);
    if (!image) {
        if (view) {
            [view removeFromSuperview];
            objc_setAssociatedObject(window, &MGWallpaperViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    if (!view) {
        view = [[MGWallpaperView alloc] initWithFrame:window.bounds];
        objc_setAssociatedObject(window, &MGWallpaperViewKey, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    view.frame = window.bounds;
    [view applyImage:image dim:[[MGSettings shared] number:@"backgroundDim"]];
    if (view.superview != window) {
        [window insertSubview:view atIndex:0];
    } else if (window.subviews.firstObject != view) {
        [window sendSubviewToBack:view];
    }
}

void MGUpdateAllWallpaperDimming(CGFloat dim) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ MGUpdateAllWallpaperDimming(dim); });
        return;
    }
    UIImage *image = MGCustomBackgroundImage();
    if (!image) return;
    for (UIWindow *window in MGWindows.allObjects) {
        MGWallpaperView *view = objc_getAssociatedObject(window, &MGWallpaperViewKey);
        if (view) [view applyImage:image dim:dim];
    }
}

#pragma mark - Host Styling

static MGVisualState *MGRemember(UIView *view) {
    MGStartGlassObservers();
    MGVisualState *state = objc_getAssociatedObject(view, &MGStateKey);
    if (!state) {
        state = [MGVisualState new];
        state.background = view.backgroundColor;
        state.tint = view.tintColor;
        state.radius = view.layer.cornerRadius;
        state.borderWidth = view.layer.borderWidth;
        state.opaque = view.opaque;
        if (view.layer.borderColor) state.border = [UIColor colorWithCGColor:view.layer.borderColor];
        if ([view isKindOfClass:[UILabel class]]) state.text = ((UILabel *)view).textColor;
        objc_setAssociatedObject(view, &MGStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [MGViews addObject:view];
    }
    return state;
}

static void MGRestore(UIView *view) {
    [objc_getAssociatedObject(view, &MGEffectKey) removeFromSuperview];
    objc_setAssociatedObject(view, &MGEffectKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGVisualState *state = objc_getAssociatedObject(view, &MGStateKey);
    if (!state) return;
    view.opaque = state.opaque;
    view.layer.opaque = state.opaque;
    view.backgroundColor = state.background;
    view.tintColor = state.tint;
    view.layer.cornerRadius = state.radius;
    view.layer.borderWidth = state.borderWidth;
    view.layer.borderColor = state.border.CGColor;
    if ([view isKindOfClass:[UILabel class]]) ((UILabel *)view).textColor = state.text;
    if (@available(iOS 15.0, *)) {
        if ((state.ownsButtonConfiguration || state.hostBackgroundConfiguration) && [view isKindOfClass:[UIButton class]]) {
            ((UIButton *)view).configuration = state.configuration;
        }
    }
    state.generation = 0;
}

void MGInstallGlass(UIView *view) {
    if (!view || !NSThread.isMainThread) return;
    if ([view isKindOfClass:[UINavigationBar class]] || [view isKindOfClass:[UITabBar class]] || [view isKindOfClass:[UIToolbar class]]) { MGStyleBar(view); return; }
    if ([view isKindOfClass:[UIButton class]]) { MGStyleButton((UIButton *)view); return; }
    MGVisualState *state = MGRemember(view);
    [MGRoots addObject:view];
    BOOL panel = view.bounds.size.height > 0 && view.bounds.size.height <= 180 && ![view isKindOfClass:[UIScrollView class]];
    // Content screens share a flat theme background. Foreground panels carry
    // glass; no full-screen live blur or per-row material is needed.
    if (!panel) { view.backgroundColor = MGBackgroundColor(); return; }
    if (!MGGlassEnabled()) { MGRestore(view); view.backgroundColor = MGBackgroundColor(); return; }
    if (state.generation == MGThemeGeneration && objc_getAssociatedObject(view, &MGEffectKey)) return;
    [objc_getAssociatedObject(view, &MGEffectKey) removeFromSuperview];
    UIVisualEffectView *effect = MGCreateGlassView([[MGSettings shared] number:@"roundness"], NO, NO);
    effect.accessibilityIdentifier = @"mg.panelGlass";
    effect.frame = view.bounds;
    effect.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    effect.userInteractionEnabled = NO;
    effect.accessibilityElementsHidden = YES;
    effect.layer.zPosition = -1;
    [view insertSubview:effect atIndex:0];
    view.backgroundColor = UIColor.clearColor;
    view.opaque = NO;
    objc_setAssociatedObject(view, &MGEffectKey, effect, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    state.generation = MGThemeGeneration;
}

void MGStyleButton(UIButton *button) {
    if (!button || !NSThread.isMainThread) return;
    MGVisualState *state = MGRemember(button);
    if (state.generation == MGThemeGeneration) return;
    if (@available(iOS 15.0, *)) if (!state.ownsButtonConfiguration) { state.configuration = [button.configuration copy]; state.ownsButtonConfiguration = YES; }
    BOOL glass = MGGlassEnabled() && [[MGSettings shared] flag:@"glassButtons"];
    button.tintColor = MGAccentColor();
    if (glass) {
        if (@available(iOS 15.0, *)) {
            UIButtonConfiguration *original = state.configuration, *configuration = nil;
            if (MGUseNativeLiquidGlass()) {
                // Clear glass keeps icon controls from becoming opaque grey tiles.
                SEL factory = NSSelectorFromString(@"clearGlassButtonConfiguration");
                if ([UIButtonConfiguration respondsToSelector:factory]) configuration = ((id (*)(id, SEL))objc_msgSend)([UIButtonConfiguration class], factory);
            }
            if (!configuration) {
                configuration = [UIButtonConfiguration plainButtonConfiguration];
                configuration.background = [UIBackgroundConfiguration clearConfiguration];
                configuration.background.strokeColor = [MGTextColor() colorWithAlphaComponent:.12];
                configuration.background.strokeWidth = .5;
                if (!MGLowPowerMode()) {
                    configuration.background.visualEffect = MGMaterial();
                } else {
                    configuration.background.backgroundColor = [MGBackgroundColor() colorWithAlphaComponent:.85];
                }
            }
            configuration.baseForegroundColor = MGAccentColor();
            configuration.title = original.title ?: [button titleForState:UIControlStateNormal];
            configuration.image = original.image ?: [button imageForState:UIControlStateNormal];
            configuration.imagePadding = original ? original.imagePadding : 6;
            configuration.imagePlacement = original ? original.imagePlacement : NSDirectionalRectEdgeLeading;
            configuration.contentInsets = original ? original.contentInsets : NSDirectionalEdgeInsetsMake(7, 12, 7, 12);
            configuration.titleTextAttributesTransformer = original.titleTextAttributesTransformer;
            configuration.buttonSize = original ? original.buttonSize : UIButtonConfigurationSizeMedium;
            configuration.background.cornerRadius = [[MGSettings shared] number:@"roundness"];
            configuration.cornerStyle = [[MGSettings shared] number:@"roundness"] >= 28 ? UIButtonConfigurationCornerStyleCapsule : UIButtonConfigurationCornerStyleFixed;
            button.configuration = configuration;
            button.backgroundColor = UIColor.clearColor;
        } else {
            button.backgroundColor = UIColor.clearColor;
            button.layer.cornerRadius = [[MGSettings shared] number:@"roundness"];
            button.layer.borderColor = [MGTextColor() colorWithAlphaComponent:.12].CGColor;
            button.layer.borderWidth = .5;
        }
    } else {
        if (@available(iOS 15.0, *)) button.configuration = state.configuration;
        button.backgroundColor = state.background;
        button.layer.cornerRadius = state.radius;
        button.layer.borderWidth = state.borderWidth;
        button.layer.borderColor = state.border.CGColor;
    }
    state.generation = MGThemeGeneration;
}

static BOOL MGSpotifyController(UIViewController *controller) {
    if (!controller.isViewLoaded) return NO;
    NSString *name = NSStringFromClass(controller.class);
    if ([name hasPrefix:@"MG"] || [name hasPrefix:@"Manga"] || [name hasPrefix:@"PHPicker"]) return NO;
    NSBundle *bundle = [NSBundle bundleForClass:controller.class];
    return [name hasPrefix:@"SPT"] || [bundle.bundleIdentifier.lowercaseString containsString:@"spotify"] || bundle == NSBundle.mainBundle;
}

static BOOL MGIsPresentedController(UIViewController *controller) {
    for (UIViewController *cur = controller; cur; cur = cur.parentViewController) {
        if (cur.presentingViewController) return YES;
    }
    return NO;
}

static BOOL MGIsFullScreenNowPlayingController(UIViewController *controller) {
    if (!controller) return NO;
    NSString *lower = NSStringFromClass(controller.class).lowercaseString;
    return [lower containsString:@"nowplaying"] && ![lower containsString:@"bar"] && ![lower containsString:@"mini"];
}

static UIViewController *MGHostOwner(UIView *view) {
    UIResponder *owner = view.nextResponder;
    for (NSUInteger depth = 0; owner && depth < 28; depth++, owner = owner.nextResponder) {
        if ([owner isKindOfClass:[UIViewController class]]) {
            return MGSpotifyController((UIViewController *)owner) ? (UIViewController *)owner : nil;
        }
    }
    return nil;
}

static BOOL MGIsSpotifyMiniPlayerClass(NSString *lower) {
    return [lower containsString:@"nowplayingbar"] || [lower containsString:@"nowplaying_bar"] ||
           [lower containsString:@"miniplayer"] || [lower containsString:@"nowplayingmini"] ||
           [lower containsString:@"playerbar"];
}

static BOOL MGProtectedChrome(UIView *view) {
    for (NSUInteger depth = 0; view && depth < 24; depth++, view = view.superview) {
        if ([view.accessibilityIdentifier hasPrefix:@"mg."]) return YES;
        if (objc_getAssociatedObject(view, &MGMiniRootKey) || objc_getAssociatedObject(view, &MGMiniCardKey)) return YES;
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        if ([view isKindOfClass:[UINavigationBar class]] || [view isKindOfClass:[UITabBar class]] ||
            [view isKindOfClass:[UIToolbar class]] || [view isKindOfClass:[UIVisualEffectView class]] ||
            [name containsString:@"tabbar"] || [name containsString:@"bottomnavigation"] ||
            MGIsSpotifyMiniPlayerClass(name) || [name hasPrefix:@"mg"]) return YES;
    }
    return NO;
}

static BOOL MGHostView(UIView *view) { return !MGProtectedChrome(view) && MGHostOwner(view) != nil; }

static BOOL MGIsDarkNeutralCGColor(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID()) return NO;
    CGFloat a = CGColorGetAlpha(color);
    if (a < 0.45) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    if (n == 2) {
        CGFloat w = c[0];
        return w <= 0.28 || (a >= 0.85 && w >= 0.88);
    }
    if (n >= 4) {
        CGFloat r = c[0], g = c[1], b = c[2];
        CGFloat hi = MAX(r, MAX(g, b)), lo = MIN(r, MIN(g, b));
        CGFloat spread = hi - lo;
        if (spread <= 0.12 && hi <= 0.28) return YES;
        return a >= 0.85 && spread <= 0.08 && hi >= 0.88;
    }
    return NO;
}

static BOOL MGColorIsNeutralSurface(UIColor *color, UITraitCollection *traits) {
    if (!color || color == UIColor.clearColor) return NO;
    UIColor *resolved = traits ? [color resolvedColorWithTraitCollection:traits] : color;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a]) {
        return MGIsDarkNeutralCGColor(resolved.CGColor);
    }
    if (a < 0.05) return NO;
    CGFloat hi = MAX(r, MAX(g, b)), lo = MIN(r, MIN(g, b));
    CGFloat spread = hi - lo;
    // Catch Spotify dark charcoal (#000000 / #121212 / #181818 / #1F1F1F) and opaque light neutral surfaces,
    // without touching colored buttons (green Play) or translucent white chips (alpha ~ 0.15).
    if (a >= 0.45 && spread <= 0.12 && hi <= 0.30) return YES;
    return a >= 0.80 && spread <= 0.09;
}

static void MGSoftenSurface(UIView *view) {
    if (!view) return;
    CGSize sz = view.bounds.size;
    // Never strip tiny badges, indicator dots, or thin progress tracks.
    if (sz.height > 0 && sz.height <= 6) return;
    if (sz.width > 0 && sz.width <= 46 && sz.height > 0 && sz.height <= 46) return;
    UIColor *current = view.backgroundColor;
    CGColorRef layerColor = view.layer.backgroundColor;
    BOOL matchView = current && current != UIColor.clearColor && MGColorIsNeutralSurface(current, view.traitCollection);
    BOOL matchLayer = !matchView && layerColor && MGIsDarkNeutralCGColor(layerColor);
    if (!matchView && !matchLayer) {
        // Even an already-clear wrapper marked opaque can composite black.
        if (MGHasCustomBackground() && view.opaque && (!current || current == UIColor.clearColor) && !layerColor &&
            ![view isKindOfClass:UIImageView.class] && ![view isKindOfClass:UILabel.class] && ![view isKindOfClass:UIControl.class]) {
            view.opaque = NO;
            view.layer.opaque = NO;
        }
        return;
    }
    MGRemember(view);
    view.backgroundColor = UIColor.clearColor;
    view.layer.backgroundColor = NULL;
    view.opaque = NO;
    view.layer.opaque = NO;
}

static BOOL MGGradientIsDarkNeutralOnly(NSArray *colors) {
    if (!colors.count) return NO;
    BOOL hasDarkOpaqueStop = NO;
    BOOL hasVividStop = NO;
    for (id item in colors) {
        CGColorRef cg = (__bridge CGColorRef)item;
        if (!cg || CFGetTypeID(cg) != CGColorGetTypeID()) continue;
        CGFloat a = CGColorGetAlpha(cg);
        const CGFloat *c = CGColorGetComponents(cg);
        size_t n = CGColorGetNumberOfComponents(cg);
        if (n == 2) {
            if (a >= 0.55 && c[0] <= 0.25) hasDarkOpaqueStop = YES;
        } else if (n >= 4) {
            CGFloat hi = MAX(c[0], MAX(c[1], c[2])), lo = MIN(c[0], MIN(c[1], c[2]));
            if (a >= 0.55 && hi <= 0.25 && (hi - lo) <= 0.14) hasDarkOpaqueStop = YES;
            if (a >= 0.45 && (hi - lo) > 0.30 && hi > 0.40) hasVividStop = YES;
        }
    }
    return hasDarkOpaqueStop && !hasVividStop;
}

static void MGSoftenDarkGradients(UIView *view) {
    if (!view || !MGHasCustomBackground()) return;
    CGSize sz = view.bounds.size;
    if (sz.width < 100 || sz.height < 28) return;
    if ([view.layer isKindOfClass:CAGradientLayer.class] && view.layer.opacity >= 0.01f) {
        CAGradientLayer *grad = (CAGradientLayer *)view.layer;
        if (MGGradientIsDarkNeutralOnly(grad.colors)) {
            if (!objc_getAssociatedObject(grad, &MGGradientOpacityKey)) {
                objc_setAssociatedObject(grad, &MGGradientOpacityKey, @(grad.opacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [MGGradients addObject:grad];
            }
            grad.opacity = 0.0f;
        }
    }
    for (CALayer *layer in view.layer.sublayers) {
        if (![layer isKindOfClass:CAGradientLayer.class] || layer.opacity < 0.01f) continue;
        CAGradientLayer *grad = (CAGradientLayer *)layer;
        if (MGGradientIsDarkNeutralOnly(grad.colors)) {
            if (!objc_getAssociatedObject(layer, &MGGradientOpacityKey)) {
                objc_setAssociatedObject(layer, &MGGradientOpacityKey, @(layer.opacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [MGGradients addObject:layer];
            }
            layer.opacity = 0.0f;
        }
    }
}

#pragma mark - Real-Time Layer & Gradient Repaint Interception

static BOOL MGIsInsideMiniPlayer(UIView *view) {
    UIView *miniRoot = MGMiniActiveRoot;
    if (!miniRoot || !view) return NO;
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:UIVisualEffectView.class] || [v.accessibilityIdentifier hasPrefix:@"mg."]) return NO;
        if (v == miniRoot || objc_getAssociatedObject(v, &MGMiniCardKey) != nil) return YES;
    }
    return NO;
}

BOOL MGShouldClearLayerColor(CALayer *layer, CGColorRef color) {
    if (!color || !NSThread.isMainThread) return NO;
    BOOL wallpaper = atomic_load_explicit(&MGHasWallpaperAtomic, memory_order_relaxed);
    UIView *miniRoot = MGMiniActiveRoot;
    if (!wallpaper && !miniRoot) return NO;

    // Path 1: Keep Spotify's mini-player card transparent so our Apple Music Liquid Glass
    // capsule never gets painted over with black or solid album color on track changes.
    if (miniRoot && MGGlassEnabled()) {
        id del = layer.delegate;
        if ([del isKindOfClass:UIView.class]) {
            UIView *view = (UIView *)del;
            if (view.layer == layer && MGIsInsideMiniPlayer(view)) {
                CGSize sz = view.bounds.size;
                // Keep progress bar (height <= 4), small dots/avatars, square artwork, images, labels, and compact controls.
                BOOL isArtwork = (sz.width >= 28 && sz.width <= 56 && fabs(sz.width - sz.height) <= 2.0 && ![view isKindOfClass:UIControl.class]);
                BOOL keep = isArtwork || [view isKindOfClass:UIImageView.class] || [view isKindOfClass:UILabel.class] ||
                    ([view isKindOfClass:UIControl.class] && sz.width > 0 && sz.width <= 100) ||
                    (sz.height > 0 && sz.height <= 4.5) ||
                    (sz.width > 0 && sz.width <= 32 && sz.height > 0 && sz.height <= 32);
                if (!keep && CGColorGetAlpha(color) >= 0.05) {
                    return YES;
                }
            }
        }
    }

    if (!wallpaper) return NO;

    // Path 2: Custom wallpaper active — pure-C fast check before touching UIKit hierarchy.
    if (!MGIsDarkNeutralCGColor(color)) return NO;

    id del = layer.delegate;
    if (![del isKindOfClass:UIView.class]) return NO;
    UIView *view = (UIView *)del;
    if (view.layer != layer || !view.window) return NO;

    // Skip controls, text, images, and glass surfaces themselves.
    if ([view isKindOfClass:UIControl.class] || [view isKindOfClass:UIImageView.class] ||
        [view isKindOfClass:UILabel.class] || [view isKindOfClass:UIVisualEffectView.class] ||
        [view isKindOfClass:UITextField.class] || [view isKindOfClass:UITextView.class]) {
        return NO;
    }

    CGSize sz = view.bounds.size;
    if (sz.height > 0 && sz.height <= 6) return NO;
    if (sz.width > 0 && sz.width <= 48 && sz.height > 0 && sz.height <= 48) return NO;

    // Protect MangaGlass chrome, system bars, and anything inside a Liquid Glass surface.
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:UIVisualEffectView.class] || [v isKindOfClass:UITabBar.class] ||
            [v isKindOfClass:UINavigationBar.class] || [v isKindOfClass:UIToolbar.class]) {
            return NO;
        }
        if ([v.accessibilityIdentifier hasPrefix:@"mg."]) return NO;
    }

    // Only clear on main Spotify screens (never presented sheets, Settings, My Songs, Manga, or full-screen NPV).
    UIViewController *owner = MGHostOwner(view);
    if (!owner || MGIsPresentedController(owner) || MGIsFullScreenNowPlayingController(owner)) {
        return NO;
    }
    return YES;
}

NSArray *MGFilterGradientColors(CAGradientLayer *layer, NSArray *colors) {
    if (!colors.count || !NSThread.isMainThread) return colors;
    BOOL wallpaper = atomic_load_explicit(&MGHasWallpaperAtomic, memory_order_relaxed);
    if (!wallpaper) return colors;
    if (!MGGradientIsDarkNeutralOnly(colors)) return colors;

    UIView *view = nil;
    for (CALayer *cur = layer; cur && !view; cur = cur.superlayer) {
        if ([cur.delegate isKindOfClass:UIView.class]) view = (UIView *)cur.delegate;
    }
    if (!view || !view.window) return colors;
    CGSize sz = layer.bounds.size;
    if (sz.width > 0 && sz.width < 100) return colors;
    if (sz.height > 0 && sz.height < 24) return colors;
    for (UIView *v = view; v; v = v.superview) {
        if ([v isKindOfClass:UIVisualEffectView.class] || [v.accessibilityIdentifier hasPrefix:@"mg."]) return colors;
    }
    UIViewController *owner = MGHostOwner(view);
    if (!owner || MGIsPresentedController(owner) || MGIsFullScreenNowPlayingController(owner)) return colors;

    NSMutableArray *mapped = [NSMutableArray arrayWithCapacity:colors.count];
    CGColorRef clearCG = UIColor.clearColor.CGColor;
    for (NSUInteger i = 0; i < colors.count; i++) {
        [mapped addObject:(__bridge id)clearCG];
    }
    return mapped;
}

#pragma mark - Apple Music Liquid Glass Mini-Player

static UIView *MGFindMiniPlayerCard(UIView *host) {
    UIView *cached = objc_getAssociatedObject(host, &MGMiniCardKey);
    if (cached && [cached isDescendantOfView:host] && cached.bounds.size.width >= 180 && cached.bounds.size.height >= 36) {
        return cached;
    }
    UIView *bestPainted = nil;
    CGFloat bestPaintedArea = 0;
    UIView *bestFallback = nil;
    CGFloat bestFallbackArea = 0;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:host];
    for (NSUInteger i = 0; i < queue.count && i < 120; i++) {
        UIView *v = queue[i];
        if (v.hidden || v.alpha < 0.05 || [v isKindOfClass:UIVisualEffectView.class] || [v.accessibilityIdentifier hasPrefix:@"mg."]) continue;
        if (v != host) {
            CGSize sz = v.bounds.size;
            if (sz.width >= 200 && sz.height >= 40 && sz.height <= 120) {
                CGRect inHost = [v convertRect:v.bounds toView:host];
                if (CGRectGetWidth(inHost) >= 200 && CGRectGetHeight(inHost) >= 40 && CGRectGetHeight(inHost) <= 120) {
                    CGFloat area = sz.width * sz.height;
                    CGColorRef bg = v.layer.backgroundColor ?: v.backgroundColor.CGColor;
                    BOOL painted = bg && CGColorGetAlpha(bg) > 0.2;
                    if (painted && area > bestPaintedArea) {
                        bestPaintedArea = area;
                        bestPainted = v;
                    }
                    if (area > bestFallbackArea && sz.width <= host.bounds.size.width - 4) {
                        bestFallbackArea = area;
                        bestFallback = v;
                    }
                }
            }
        }
        if (![v isKindOfClass:UIImageView.class] && ![v isKindOfClass:UILabel.class] && queue.count < 120) {
            [queue addObjectsFromArray:v.subviews];
        }
    }
    UIView *found = bestPainted ?: bestFallback;
    if (found) {
        objc_setAssociatedObject(host, &MGMiniCardKey, found, OBJC_ASSOCIATION_ASSIGN);
        objc_setAssociatedObject(found, &MGMiniCardKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return found;
}

static void MGStripMiniPlayerCard(UIView *view, UIView *card) {
    if (!view || [view isKindOfClass:UIVisualEffectView.class] || [view.accessibilityIdentifier hasPrefix:@"mg."]) return;
    CGSize sz = view.bounds.size;
    // Preserve & round square artwork on the leading third of the mini-player capsule.
    if (view != card && sz.width >= 28 && sz.width <= 56 && fabs(sz.width - sz.height) <= 2.0 && ![view isKindOfClass:UIControl.class]) {
        CGRect inCard = [view convertRect:view.bounds toView:card];
        if (CGRectGetMinX(inCard) < CGRectGetWidth(card.bounds) * 0.35) {
            view.layer.cornerRadius = 10;
            view.layer.cornerCurve = kCACornerCurveContinuous;
            view.clipsToBounds = YES;
            return;
        }
    }
    BOOL isProgress = (sz.height > 0 && sz.height <= 4.5);
    BOOL isTiny = (sz.width > 0 && sz.width <= 32 && sz.height > 0 && sz.height <= 32);
    BOOL isContent = [view isKindOfClass:UIImageView.class] || [view isKindOfClass:UILabel.class] ||
                     ([view isKindOfClass:UIControl.class] && sz.width > 0 && sz.width <= 100);
    if (!isProgress && !isTiny && !isContent) {
        if (view.backgroundColor && view.backgroundColor != UIColor.clearColor) {
            MGRemember(view);
            view.backgroundColor = UIColor.clearColor;
        }
        view.layer.backgroundColor = NULL;
        view.opaque = NO;
        view.layer.opaque = NO;
        if ([view.layer isKindOfClass:CAGradientLayer.class] || [NSStringFromClass(view.class) containsString:@"GradientView"]) {
            view.hidden = YES;
        }
        for (CALayer *sub in view.layer.sublayers) {
            if ([sub isKindOfClass:CAGradientLayer.class]) sub.hidden = YES;
        }
    }
    for (UIView *sub in view.subviews) MGStripMiniPlayerCard(sub, card);
}

static void MGApplyMiniPlayerGlass(UIView *host, UIView *card) {
    if (!host || !card || !host.window) return;
    if (!MGGlassEnabled()) return;
    MGMiniActiveRoot = host;
    objc_setAssociatedObject(host, &MGMiniRootKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CGRect frame = (card == host) ? host.bounds : [card convertRect:card.bounds toView:host];
    if (frame.size.width < 160 || frame.size.height < 36) return;

    // Shape the card into a clean floating Apple Music capsule.
    CGFloat radius = CGRectGetHeight(card.bounds) / 2.0;
    if (card != host) {
        if (fabs(card.layer.cornerRadius - radius) > 0.5) {
            card.layer.cornerRadius = radius;
            card.layer.cornerCurve = kCACornerCurveContinuous;
        }
        card.clipsToBounds = YES;
    }
    MGStripMiniPlayerCard(card, card);
    host.backgroundColor = UIColor.clearColor;
    host.layer.backgroundColor = NULL;
    host.opaque = NO;
    host.layer.opaque = NO;

    UIVisualEffectView *glass = objc_getAssociatedObject(host, &MGMiniGlassKey);
    BOOL needStyle = !glass || (glass.tag != (NSInteger)MGThemeGeneration);
    if (!glass) {
        glass = MGCreateGlassView(radius, YES, YES);
        glass.accessibilityIdentifier = @"mg.spotifyMiniGlass";
        glass.userInteractionEnabled = NO;
        glass.accessibilityElementsHidden = YES;
        objc_setAssociatedObject(host, &MGMiniGlassKey, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(glass.frame, frame)) {
        glass.frame = frame;
        needStyle = YES;
    }
    if (glass.superview != host) {
        [host insertSubview:glass atIndex:0];
    } else if (host.subviews.firstObject != glass) {
        [host sendSubviewToBack:glass];
    }
    if (needStyle) {
        // Pure Apple Music iOS 26 Liquid Glass capsule — ZERO dark black wash painted over it.
        MGStyleGlassSurface(glass, radius, YES, YES);
        glass.tag = (NSInteger)MGThemeGeneration;
    }
    MGSetMiniPlayerDiagnostics(MGUseNativeLiquidGlass() ? @"Liquid Capsule" : @"Fallback");
}

void MGStyleSpotifyMiniPlayerContainer(UIViewController *container) {
    if (!container || !NSThread.isMainThread || !container.isViewLoaded || !container.view.window) return;
    if (MGIsPresentedController(container)) return;
    MGStartGlassObservers();
    [MGMiniContainers addObject:container];
    UIView *host = container.view;
    UIView *card = MGFindMiniPlayerCard(host);
    if (card) {
        MGApplyMiniPlayerGlass(host, card);
    } else {
        MGApplyMiniPlayerGlass(host, host);
    }
}

void MGStyleSpotifyMiniPlayer(UIView *bar) {
    if (!bar || !NSThread.isMainThread || !bar.window) return;
    MGStartGlassObservers();
    [MGMiniPlayers addObject:bar];
    // If the container VC hook already styled an ancestor, don't stack a second glass pane.
    for (UIView *anc = bar.superview; anc; anc = anc.superview) {
        if (objc_getAssociatedObject(anc, &MGMiniGlassKey)) return;
    }
    UIView *card = MGFindMiniPlayerCard(bar) ?: bar;
    MGApplyMiniPlayerGlass(bar, card);
}

void MGStyleHostControl(UIView *view) {
    if (!NSThread.isMainThread || !view.window || !MGHostView(view)) return;
    if ([view isKindOfClass:[UIButton class]]) {
        // Spotify subclasses own their images, state handlers and configurations.
        // Replacing those with Apple's generic configuration erases custom content.
        MGVisualState *state = MGRemember(view);
        view.tintColor = MGAccentColor();
        MGSoftenSurface(view);
        if (@available(iOS 15.0, *)) {
            UIButton *button = (id)view;
            UIButtonConfiguration *original = button.configuration;
            UIColor *fill = original.background.backgroundColor ?: original.baseBackgroundColor;
            CGFloat red = 0, green = 0, blue = 0, alpha = 0;
            if (state.generation != MGThemeGeneration && original && MGGlassEnabled() && [[MGSettings shared] flag:@"glassButtons"] && [fill getRed:&red green:&green blue:&blue alpha:&alpha] && alpha > .1 && MAX(red, MAX(green, blue)) - MIN(red, MIN(green, blue)) < .09) {
                if (!state.hostBackgroundConfiguration) { state.configuration = [original copy]; state.hostBackgroundConfiguration = YES; }
                // Only an explicit neutral fill is cleared. Keep the existing
                // title, image, transformers, insets and Spotify update handler.
                UIButtonConfiguration *configuration = [original copy];
                configuration.baseBackgroundColor = UIColor.clearColor;
                configuration.background.backgroundColor = UIColor.clearColor;
                configuration.background.visualEffect = nil;
                UIColor *foreground = original.baseForegroundColor;
                if ([foreground getRed:&red green:&green blue:&blue alpha:&alpha] && MAX(red, MAX(green, blue)) - MIN(red, MIN(green, blue)) < .09) {
                    configuration.baseForegroundColor = [MGTextColor() colorWithAlphaComponent:alpha];
                }
                button.configuration = configuration;
                state.generation = MGThemeGeneration;
            }
        }
        NSMutableArray *backgrounds = [view.subviews mutableCopy];
        for (NSUInteger i = 0; i < backgrounds.count && i < 12; i++) {
            UIView *child = backgrounds[i];
            NSString *name = NSStringFromClass(child.class);
            if ([name hasPrefix:@"_"] || [child isKindOfClass:[UILabel class]] || [child isKindOfClass:[UIImageView class]] || [child isKindOfClass:[UIVisualEffectView class]] || [child isKindOfClass:[UIControl class]]) continue;
            MGSoftenSurface(child);
            if (backgrounds.count < 12) [backgrounds addObjectsFromArray:child.subviews];
        }
    }
    if ([view isKindOfClass:[UILabel class]] && [[MGSettings shared] flag:@"hostText"]) {
        UIView *ancestor = view.superview;
        for (NSUInteger depth = 0; ancestor && depth < 16; depth++, ancestor = ancestor.superview) {
            if (@available(iOS 15.0, *)) if ([ancestor isKindOfClass:[UIButton class]] && ((UIButton *)ancestor).configuration) return;
        }
        UILabel *label = (id)view;
        UIColor *original = ((MGVisualState *)objc_getAssociatedObject(view, &MGStateKey)).text ?: label.textColor;
        CGFloat r = 0, g = 0, b = 0, a = 0;
        if ([original getRed:&r green:&g blue:&b alpha:&a] && MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)) < .08) {
            MGRemember(view);
            label.textColor = [MGTextColor() colorWithAlphaComponent:a * (MAX(r, MAX(g, b)) < .65 ? .7 : 1)];
        }
    }
}

static void MGSoftenCellBackgroundConfig(UIView *view) {
    if (@available(iOS 15.0, *)) {
        if ([view isKindOfClass:UITableViewCell.class]) {
            UITableViewCell *cell = (UITableViewCell *)view;
            if (cell.backgroundView) MGSoftenSurface(cell.backgroundView);
            UIBackgroundConfiguration *cfg = cell.backgroundConfiguration;
            if (cfg && MGColorIsNeutralSurface(cfg.backgroundColor, view.traitCollection)) {
                UIBackgroundConfiguration *copy = [cfg copy];
                copy.backgroundColor = UIColor.clearColor;
                cell.backgroundConfiguration = copy;
            }
        } else if ([view isKindOfClass:UICollectionViewCell.class]) {
            UICollectionViewCell *cell = (UICollectionViewCell *)view;
            if (cell.backgroundView) MGSoftenSurface(cell.backgroundView);
            UIBackgroundConfiguration *cfg = cell.backgroundConfiguration;
            if (cfg && MGColorIsNeutralSurface(cfg.backgroundColor, view.traitCollection)) {
                UIBackgroundConfiguration *copy = [cfg copy];
                copy.backgroundColor = UIColor.clearColor;
                cell.backgroundConfiguration = copy;
            }
        } else if ([view isKindOfClass:UITableViewHeaderFooterView.class]) {
            UITableViewHeaderFooterView *hf = (UITableViewHeaderFooterView *)view;
            if (hf.backgroundView) MGSoftenSurface(hf.backgroundView);
            UIBackgroundConfiguration *cfg = hf.backgroundConfiguration;
            if (cfg && MGColorIsNeutralSurface(cfg.backgroundColor, view.traitCollection)) {
                UIBackgroundConfiguration *copy = [cfg copy];
                copy.backgroundColor = UIColor.clearColor;
                hf.backgroundConfiguration = copy;
            }
        }
    }
}

void MGStyleHostListSurface(UIView *view) {
    if (!NSThread.isMainThread || !view.window || !MGHostView(view)) return;
    UIViewController *owner = MGHostOwner(view);
    if (MGIsPresentedController(owner) || MGIsFullScreenNowPlayingController(owner)) return;
    MGSoftenSurface(view);
    if ([view isKindOfClass:UITableView.class] || [view isKindOfClass:UICollectionView.class]) {
        UIView *bg = [view isKindOfClass:UITableView.class] ? ((UITableView *)view).backgroundView : ((UICollectionView *)view).backgroundView;
        if (bg) MGSoftenSurface(bg);
        // Clear wrapper containers around Your Library / Playlist lists (e.g. YourLibraryContentView).
        if (MGHasCustomBackground()) {
            UIView *anc = view.superview;
            for (NSUInteger depth = 0; anc && anc != view.window && depth < 5; depth++, anc = anc.superview) {
                if (MGProtectedChrome(anc)) break;
                MGSoftenSurface(anc);
                MGSoftenDarkGradients(anc);
            }
        }
        return;
    }
    MGSoftenCellBackgroundConfig(view);
    MGSoftenDarkGradients(view);
    UIView *content = [view isKindOfClass:[UITableViewCell class]] ? ((UITableViewCell *)view).contentView
        : [view isKindOfClass:[UICollectionViewCell class]] ? ((UICollectionViewCell *)view).contentView
        : [view isKindOfClass:[UITableViewHeaderFooterView class]] ? ((UITableViewHeaderFooterView *)view).contentView
        : view;
    if (!content) return;
    if (content != view) {
        MGSoftenSurface(content);
        MGSoftenDarkGradients(content);
    }
    NSMutableArray<UIView *> *queue = [content.subviews mutableCopy];
    for (NSUInteger i = 0; i < queue.count && i < 64; i++) {
        UIView *child = queue[i];
        if (child.hidden || child.alpha < .01 || MGProtectedChrome(child)) continue;
        if ([child isKindOfClass:[UIImageView class]]) continue;
        if ([child isKindOfClass:[UILabel class]]) { MGStyleHostControl(child); continue; }
        if ([child isKindOfClass:[UIControl class]]) continue;
        MGSoftenSurface(child);
        MGSoftenDarkGradients(child);
        if (queue.count < 64) [queue addObjectsFromArray:child.subviews];
    }
}

static void MGSweepHostSubtree(UIView *root, BOOL showWallpaper, BOOL includeControls) {
    NSMutableArray *queue = [root.subviews mutableCopy];
    for (NSUInteger i = 0; i < queue.count && i < 420; i++) {
        UIView *view = queue[i];
        if (view.hidden || view.alpha < .01) continue;
        if ([view isKindOfClass:[UINavigationBar class]] || [view isKindOfClass:[UITabBar class]] || [view isKindOfClass:[UIToolbar class]]) {
            if (includeControls) MGStyleBar(view);
            continue;
        }
        if (MGProtectedChrome(view) || [view isKindOfClass:[UIImageView class]]) continue;
        if ([view isKindOfClass:[UIButton class]]) {
            if (includeControls) MGStyleHostControl(view);
            continue;
        }
        if ([view isKindOfClass:[UILabel class]]) {
            if (includeControls) MGStyleHostControl(view);
            continue;
        }
        MGSoftenSurface(view);
        if (showWallpaper) MGSoftenDarkGradients(view);
        if (queue.count < 480) [queue addObjectsFromArray:view.subviews];
    }
}

void MGStyleHostController(UIViewController *controller) {
    if (!MGSpotifyController(controller) || !NSThread.isMainThread) return;
    MGStartGlassObservers();
    [MGControllers addObject:controller];
    UIView *root = controller.view;
    if (root.window) MGUpdateWindowWallpaper(root.window);
    BOOL showWallpaper = MGHasCustomBackground() && !MGIsPresentedController(controller) && !MGIsFullScreenNowPlayingController(controller);
    if ([objc_getAssociatedObject(controller, &MGStyledKey) unsignedIntegerValue] == MGThemeGeneration) {
        // Re-sweep dynamically added containers/headers when returning to a tab with a custom photo.
        if (showWallpaper) {
            MGSoftenSurface(root);
            MGSweepHostSubtree(root, YES, NO);
        }
        return;
    }
    objc_setAssociatedObject(controller, &MGStyledKey, @(MGThemeGeneration), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!MGProtectedChrome(root) && root.bounds.size.width >= root.window.bounds.size.width * .6 && root.bounds.size.height >= root.window.bounds.size.height * .45) {
        MGRemember(root);
        root.backgroundColor = showWallpaper ? UIColor.clearColor : MGBackgroundColor();
        if (showWallpaper) {
            root.opaque = NO;
            root.layer.opaque = NO;
            for (UIView *anc = root.superview; anc && anc != root.window; anc = anc.superview) {
                if (MGProtectedChrome(anc)) continue;
                MGSoftenSurface(anc);
            }
        }
    }
    MGSweepHostSubtree(root, showWallpaper, YES);
}

void MGStyleHostControllerLayout(UIViewController *controller) {
    if (!MGHasCustomBackground() || !NSThread.isMainThread) return;
    if (!MGSpotifyController(controller) || MGIsPresentedController(controller) || MGIsFullScreenNowPlayingController(controller)) return;
    UIView *root = controller.view;
    if (!root.window) return;
    // Fast stamp: only re-sweep when subview count or theme generation changes (zero work on steady scroll frames).
    NSUInteger subCount = root.subviews.count;
    for (UIView *sub in root.subviews) subCount += sub.subviews.count;
    NSUInteger stamp = (MGThemeGeneration << 16) ^ subCount;
    if ([objc_getAssociatedObject(controller, &MGLayoutStampKey) unsignedIntegerValue] == stamp) return;
    objc_setAssociatedObject(controller, &MGLayoutStampKey, @(stamp), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MGSoftenSurface(root);
    for (UIView *anc = root.superview; anc && anc != root.window; anc = anc.superview) {
        if (MGProtectedChrome(anc)) continue;
        MGSoftenSurface(anc);
    }
    MGSweepHostSubtree(root, YES, NO);
}

static void MGRestoreBar(UIView *bar) {
    MGBarState *state = objc_getAssociatedObject(bar, &MGBarKey);
    if (!state) return;
    if ([bar isKindOfClass:[UINavigationBar class]]) { UINavigationBar *nav = (id)bar; nav.standardAppearance = state.standard; nav.compactAppearance = state.compact; nav.scrollEdgeAppearance = state.edge; if (@available(iOS 15.0, *)) nav.compactScrollEdgeAppearance = state.compactEdge; }
    if ([bar isKindOfClass:[UIToolbar class]]) { UIToolbar *toolbar = (id)bar; toolbar.standardAppearance = state.standard; toolbar.compactAppearance = state.compact; if (@available(iOS 15.0, *)) { toolbar.scrollEdgeAppearance = state.edge; toolbar.compactScrollEdgeAppearance = state.compactEdge; } }
    if ([bar isKindOfClass:[UITabBar class]]) { UITabBar *tab = (id)bar; tab.standardAppearance = state.standard; if (@available(iOS 15.0, *)) tab.scrollEdgeAppearance = state.edge; }
    bar.tintColor = state.tint;
}

void MGStyleBar(UIView *bar) {
    if (!bar || !NSThread.isMainThread) return;
    MGStartGlassObservers();
    [MGBars addObject:bar];
    MGBarState *state = objc_getAssociatedObject(bar, &MGBarKey);
    if (!state) {
        state = [MGBarState new];
        state.tint = bar.tintColor;
        if ([bar isKindOfClass:[UINavigationBar class]]) { UINavigationBar *nav = (id)bar; state.standard = [nav.standardAppearance copy]; state.compact = [nav.compactAppearance copy]; state.edge = [nav.scrollEdgeAppearance copy]; if (@available(iOS 15.0, *)) state.compactEdge = [nav.compactScrollEdgeAppearance copy]; }
        if ([bar isKindOfClass:[UIToolbar class]]) { UIToolbar *toolbar = (id)bar; state.standard = [toolbar.standardAppearance copy]; state.compact = [toolbar.compactAppearance copy]; if (@available(iOS 15.0, *)) { state.edge = [toolbar.scrollEdgeAppearance copy]; state.compactEdge = [toolbar.compactScrollEdgeAppearance copy]; } }
        if ([bar isKindOfClass:[UITabBar class]]) { UITabBar *tab = (id)bar; state.standard = [tab.standardAppearance copy]; if (@available(iOS 15.0, *)) state.edge = [tab.scrollEdgeAppearance copy]; }
        objc_setAssociatedObject(bar, &MGBarKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL glass = MGGlassEnabled();
    BOOL lowPower = MGLowPowerMode();
    BOOL nativeLiquid = MGUseNativeLiquidGlass();
    UIBarButtonItemAppearance *buttons = [[UIBarButtonItemAppearance alloc] initWithStyle:UIBarButtonItemStylePlain];
    buttons.normal.titleTextAttributes = @{NSForegroundColorAttributeName: MGAccentColor()};
    buttons.highlighted.titleTextAttributes = buttons.normal.titleTextAttributes;
    buttons.disabled.titleTextAttributes = @{NSForegroundColorAttributeName: [MGTextColor() colorWithAlphaComponent:.35]};
    void (^configureBarBackground)(UIBarAppearance *) = ^(UIBarAppearance *appearance) {
        if (nativeLiquid) {
            [appearance configureWithDefaultBackground];
            appearance.backgroundColor = nil;
        } else if (glass && !lowPower) {
            [appearance configureWithDefaultBackground];
            appearance.backgroundEffect = MGMaterial();
            appearance.backgroundColor = [MGBackgroundColor() colorWithAlphaComponent:.15];
        } else {
            [appearance configureWithOpaqueBackground];
            appearance.backgroundEffect = nil;
            appearance.backgroundColor = [MGBackgroundColor() colorWithAlphaComponent:(glass && lowPower) ? .90 : 1.0];
        }
    };
    if ([bar isKindOfClass:[UINavigationBar class]]) {
        UINavigationBar *nav = (id)bar;
        UINavigationBarAppearance *appearance = [state.standard copy];
        configureBarBackground(appearance);
        appearance.titleTextAttributes = @{NSForegroundColorAttributeName: MGTextColor()};
        appearance.largeTitleTextAttributes = appearance.titleTextAttributes;
        appearance.buttonAppearance = buttons;
        appearance.doneButtonAppearance = buttons;
        appearance.backButtonAppearance = buttons;
        nav.standardAppearance = appearance;
        nav.compactAppearance = appearance;
        nav.scrollEdgeAppearance = appearance;
        if (@available(iOS 15.0, *)) nav.compactScrollEdgeAppearance = appearance;
    }
    if ([bar isKindOfClass:[UIToolbar class]]) {
        UIToolbar *toolbar = (id)bar;
        UIToolbarAppearance *appearance = [state.standard copy];
        configureBarBackground(appearance);
        appearance.buttonAppearance = buttons;
        appearance.doneButtonAppearance = buttons;
        toolbar.standardAppearance = appearance;
        toolbar.compactAppearance = appearance;
        if (@available(iOS 15.0, *)) { toolbar.scrollEdgeAppearance = appearance; toolbar.compactScrollEdgeAppearance = appearance; }
    }
    if ([bar isKindOfClass:[UITabBar class]]) {
        UITabBar *tab = (id)bar;
        UITabBarAppearance *appearance = [state.standard copy];
        configureBarBackground(appearance);
        for (UITabBarItemAppearance *item in @[appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance, appearance.compactInlineLayoutAppearance]) {
            item.normal.iconColor = [MGTextColor() colorWithAlphaComponent:.65];
            item.normal.titleTextAttributes = @{NSForegroundColorAttributeName: [MGTextColor() colorWithAlphaComponent:.65]};
            item.selected.iconColor = MGAccentColor();
            item.selected.titleTextAttributes = @{NSForegroundColorAttributeName: MGAccentColor()};
        }
        tab.standardAppearance = appearance;
        if (@available(iOS 15.0, *)) tab.scrollEdgeAppearance = appearance;
    }
    bar.tintColor = MGAccentColor();
    bar.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
    bar.overrideUserInterfaceStyle = MGLightTheme() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
}

void MGConfigureNavigationAppearance(UINavigationController *controller) {
    controller.overrideUserInterfaceStyle = MGLightTheme() ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    controller.view.tintColor = MGAccentColor();
    MGStyleBar(controller.navigationBar);
    MGStyleBar(controller.toolbar);
}

@interface MGGlassObserver : NSObject
@end
@implementation MGGlassObserver
- (void)refresh:(NSNotification *)notification {
    NSString *key = notification.userInfo[@"key"];
    if (key && !MGIsAppearancePreference(key)) return;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refresh:nil]; });
        return;
    }
    ++MGThemeGeneration;
    MGEnableLiquidGlassRuntime();
    for (UIWindow *window in MGWindows.allObjects) MGUpdateWindowWallpaper(window);
    for (CALayer *grad in MGGradients.allObjects) {
        NSNumber *orig = objc_getAssociatedObject(grad, &MGGradientOpacityKey);
        if (orig) {
            grad.opacity = orig.floatValue;
            objc_setAssociatedObject(grad, &MGGradientOpacityKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (UIView *view in MGViews.allObjects) MGRestore(view);
    for (UIView *bar in MGBars.allObjects) { MGRestoreBar(bar); MGStyleBar(bar); }
    for (UIViewController *mc in MGMiniContainers.allObjects) if (mc.isViewLoaded && mc.view.window) MGStyleSpotifyMiniPlayerContainer(mc);
    for (UIView *mini in MGMiniPlayers.allObjects) if (mini.window) MGStyleSpotifyMiniPlayer(mini);
    for (UIView *root in MGRoots.allObjects) if (root.window) MGInstallGlass(root);
    for (UIViewController *controller in MGControllers.allObjects) if (controller.view.window) MGStyleHostController(controller);
    for (UIView *view in MGViews.allObjects) if (view.window && [view isKindOfClass:[UIButton class]]) {
        MGVisualState *state = objc_getAssociatedObject(view, &MGStateKey);
        if (state.ownsButtonConfiguration) MGStyleButton((UIButton *)view); else MGStyleHostControl(view);
    }
}
- (void)didBecomeActive:(NSNotification *)notification {
    (void)notification;
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self didBecomeActive:nil]; });
        return;
    }
    MGEnableLiquidGlassRuntime();
    for (UIWindow *window in MGWindows.allObjects) MGUpdateWindowWallpaper(window);
    for (UIViewController *mc in MGMiniContainers.allObjects) if (mc.isViewLoaded && mc.view.window) MGStyleSpotifyMiniPlayerContainer(mc);
}
@end

void MGStartGlassObservers(void) {
    static dispatch_once_t once;
    static MGGlassObserver *observer;
    dispatch_once(&once, ^{
        MGViews = [NSHashTable weakObjectsHashTable];
        MGRoots = [NSHashTable weakObjectsHashTable];
        MGBars = [NSHashTable weakObjectsHashTable];
        MGMiniPlayers = [NSHashTable weakObjectsHashTable];
        MGMiniContainers = [NSHashTable weakObjectsHashTable];
        MGGradients = [NSHashTable weakObjectsHashTable];
        MGControllers = [NSHashTable weakObjectsHashTable];
        MGWindows = [NSHashTable weakObjectsHashTable];
        observer = [MGGlassObserver new];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:observer selector:@selector(refresh:) name:MGSettingsDidChangeNotification object:nil];
        [center addObserver:observer selector:@selector(refresh:) name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];
        [center addObserver:observer selector:@selector(refresh:) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
        [center addObserver:observer selector:@selector(didBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    });
}
