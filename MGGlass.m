#import "MGGlass.h"
#import "MGSettings.h"
#import <ImageIO/ImageIO.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <math.h>

static char MGStateKey, MGEffectKey, MGBarKey, MGStyledKey, MGWallpaperViewKey;
static NSHashTable<UIView *> *MGViews, *MGRoots, *MGBars;
static NSHashTable<UIViewController *> *MGControllers;
static NSHashTable<UIWindow *> *MGWindows;
static NSUInteger MGThemeGeneration = 1;

static UIImage *MGWallpaperCache = nil;
static BOOL MGWallpaperChecked = NO;

@interface MGVisualState : NSObject
@property (nonatomic, strong) UIColor *background, *tint, *text, *border;
@property (nonatomic) CGFloat radius, borderWidth;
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

BOOL MGUseNativeLiquidGlass(void) {
    if (!MGGlassEnabled() || MGLowPowerMode()) return NO;
    if (@available(iOS 26.0, *)) {
        return NSClassFromString(@"UIGlassEffect") != nil;
    }
    return NO;
}

UIVisualEffect *MGGlassEffectInteractive(BOOL interactive) {
    if (!MGGlassEnabled() || MGLowPowerMode()) return nil;
    if (@available(iOS 26.0, *)) {
        Class type = NSClassFromString(@"UIGlassEffect");
        SEL factory = NSSelectorFromString(@"effectWithStyle:");
        if (type && [type respondsToSelector:factory]) {
            NSInteger style = [[[MGSettings shared] text:@"glassStyle"] isEqualToString:@"clear"] ? 1 : 0;
            id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(type, factory, style);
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
    }
    return MGMaterial();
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
            SEL withRadSel = NSSelectorFromString(@"configurationWithRadius:");
            if (radCls && [radCls respondsToSelector:fixedSel] && [cfgCls respondsToSelector:withRadSel]) {
                id rad = ((id (*)(id, SEL, CGFloat))objc_msgSend)(radCls, fixedSel, radius);
                if (rad) cfg = ((id (*)(id, SEL, id))objc_msgSend)(cfgCls, withRadSel, rad);
            }
        }
        if (cfg) {
            ((void (*)(id, SEL, id))objc_msgSend)(view, setCornerCfg, cfg);
            return YES;
        }
    }
    return NO;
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
        surface.effect = nil;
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
    }
    return MGWallpaperCache;
}

BOOL MGHasCustomBackground(void) {
    return MGCustomBackgroundImage() != nil;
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
    UIVisualEffectView *effect = [[UIVisualEffectView alloc] initWithEffect:nil];
    effect.accessibilityIdentifier = @"mg.panelGlass";
    effect.frame = view.bounds;
    effect.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    effect.userInteractionEnabled = NO;
    effect.accessibilityElementsHidden = YES;
    effect.layer.zPosition = -1;
    MGStyleGlassSurface(effect, [[MGSettings shared] number:@"roundness"], NO, NO);
    [view insertSubview:effect atIndex:0];
    view.backgroundColor = UIColor.clearColor;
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
    if ([name hasPrefix:@"MG"] || [name hasPrefix:@"Manga"]) return NO;
    NSBundle *bundle = [NSBundle bundleForClass:controller.class];
    return [name hasPrefix:@"SPT"] || [bundle.bundleIdentifier.lowercaseString containsString:@"spotify"] || bundle == NSBundle.mainBundle;
}

static BOOL MGIsPresentedController(UIViewController *controller) {
    for (UIViewController *cur = controller; cur; cur = cur.parentViewController) {
        if (cur.presentingViewController) return YES;
    }
    return NO;
}

static UIViewController *MGHostOwner(UIView *view) {
    UIResponder *owner = view.nextResponder;
    for (NSUInteger depth = 0; owner && depth < 24; depth++, owner = owner.nextResponder) {
        if ([owner isKindOfClass:[UIViewController class]]) {
            return MGSpotifyController((UIViewController *)owner) ? (UIViewController *)owner : nil;
        }
    }
    return nil;
}

static BOOL MGProtectedChrome(UIView *view) {
    for (NSUInteger depth = 0; view && depth < 24; depth++, view = view.superview) {
        if ([view.accessibilityIdentifier hasPrefix:@"mg."]) return YES;
        NSString *name = NSStringFromClass(view.class).lowercaseString;
        if ([view isKindOfClass:[UINavigationBar class]] || [view isKindOfClass:[UITabBar class]] || [view isKindOfClass:[UIToolbar class]] || [view isKindOfClass:[UIVisualEffectView class]] || [name containsString:@"tabbar"] || [name containsString:@"bottomnavigation"] || [name hasPrefix:@"mg"]) return YES;
    }
    return NO;
}

static BOOL MGHostView(UIView *view) { return !MGProtectedChrome(view) && MGHostOwner(view) != nil; }

static void MGSoftenSurface(UIView *view) {
    UIColor *original = ((MGVisualState *)objc_getAssociatedObject(view, &MGStateKey)).background ?: view.backgroundColor;
    if (!original) return;
    UIColor *resolved = [original resolvedColorWithTraitCollection:view.traitCollection];
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![resolved getRed:&r green:&g blue:&b alpha:&a] || a < .8 || MAX(r, MAX(g, b)) - MIN(r, MIN(g, b)) > .09) return;
    MGRemember(view);
    view.backgroundColor = UIColor.clearColor;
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

void MGStyleHostListSurface(UIView *view) {
    if (!NSThread.isMainThread || !view.window || !MGHostView(view)) return;
    MGSoftenSurface(view);
    UIView *content = [view isKindOfClass:[UITableViewCell class]] ? ((UITableViewCell *)view).contentView : [view isKindOfClass:[UICollectionViewCell class]] ? ((UICollectionViewCell *)view).contentView : nil;
    if (!content) return;
    MGSoftenSurface(content);
    NSMutableArray *queue = [content.subviews mutableCopy];
    for (NSUInteger i = 0; i < queue.count && i < 24; i++) {
        UIView *child = queue[i];
        if ([child isKindOfClass:[UILabel class]]) MGStyleHostControl(child);
        if (![child isKindOfClass:[UIControl class]] && ![child isKindOfClass:[UIImageView class]] && queue.count < 24) [queue addObjectsFromArray:child.subviews];
    }
}

void MGStyleHostController(UIViewController *controller) {
    if (!MGSpotifyController(controller) || !NSThread.isMainThread) return;
    MGStartGlassObservers();
    [MGControllers addObject:controller];
    UIView *root = controller.view;
    if (root.window) MGUpdateWindowWallpaper(root.window);
    if ([objc_getAssociatedObject(controller, &MGStyledKey) unsignedIntegerValue] == MGThemeGeneration) return;
    objc_setAssociatedObject(controller, &MGStyledKey, @(MGThemeGeneration), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL showWallpaper = MGHasCustomBackground() && !MGIsPresentedController(controller);
    if (!MGProtectedChrome(root) && root.bounds.size.width >= root.window.bounds.size.width * .6 && root.bounds.size.height >= root.window.bounds.size.height * .45) {
        MGRemember(root);
        root.backgroundColor = showWallpaper ? UIColor.clearColor : MGBackgroundColor();
        if (showWallpaper) {
            for (UIView *anc = root.superview; anc && anc != root.window; anc = anc.superview) {
                if (MGProtectedChrome(anc)) continue;
                MGSoftenSurface(anc);
            }
        }
    }
    NSMutableArray *queue = [root.subviews mutableCopy];
    for (NSUInteger i = 0; i < queue.count && i < 280; i++) {
        UIView *view = queue[i];
        if (view.hidden || view.alpha < .01) continue;
        if ([view isKindOfClass:[UINavigationBar class]] || [view isKindOfClass:[UITabBar class]] || [view isKindOfClass:[UIToolbar class]]) { MGStyleBar(view); continue; }
        if (MGProtectedChrome(view) || [view isKindOfClass:[UIImageView class]]) continue;
        if ([view isKindOfClass:[UIButton class]]) { MGStyleHostControl(view); continue; }
        if ([view isKindOfClass:[UILabel class]]) { MGStyleHostControl(view); continue; }
        MGSoftenSurface(view);
        if (queue.count < 380) [queue addObjectsFromArray:view.subviews];
    }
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
    for (UIWindow *window in MGWindows.allObjects) MGUpdateWindowWallpaper(window);
    for (UIView *view in MGViews.allObjects) MGRestore(view);
    for (UIView *bar in MGBars.allObjects) { MGRestoreBar(bar); MGStyleBar(bar); }
    for (UIView *root in MGRoots.allObjects) if (root.window) MGInstallGlass(root);
    for (UIViewController *controller in MGControllers.allObjects) if (controller.view.window) MGStyleHostController(controller);
    for (UIView *view in MGViews.allObjects) if (view.window && [view isKindOfClass:[UIButton class]]) {
        MGVisualState *state = objc_getAssociatedObject(view, &MGStateKey);
        if (state.ownsButtonConfiguration) MGStyleButton((UIButton *)view); else MGStyleHostControl(view);
    }
}
@end

void MGStartGlassObservers(void) {
    static dispatch_once_t once;
    static MGGlassObserver *observer;
    dispatch_once(&once, ^{
        MGViews = [NSHashTable weakObjectsHashTable];
        MGRoots = [NSHashTable weakObjectsHashTable];
        MGBars = [NSHashTable weakObjectsHashTable];
        MGControllers = [NSHashTable weakObjectsHashTable];
        MGWindows = [NSHashTable weakObjectsHashTable];
        observer = [MGGlassObserver new];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:observer selector:@selector(refresh:) name:MGSettingsDidChangeNotification object:nil];
        [center addObserver:observer selector:@selector(refresh:) name:UIAccessibilityReduceTransparencyStatusDidChangeNotification object:nil];
        [center addObserver:observer selector:@selector(refresh:) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    });
}
