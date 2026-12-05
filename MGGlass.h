#pragma once
#import <UIKit/UIKit.h>

// Runtime Liquid Glass activation (must run in %ctor before UIApplicationMain) & diagnostics.
BOOL MGEnableLiquidGlassRuntime(void);
BOOL MGLiquidGlassPlistPatched(void);
void MGSetDockDiagnostics(NSString *status);
void MGSetMiniPlayerDiagnostics(NSString *status);
NSString *MGGlassDiagnosticsSummary(void);

// Idempotent, touch-transparent materials.
BOOL MGUseNativeLiquidGlass(void);
UIVisualEffect *MGGlassEffect(void);
UIVisualEffect *MGGlassEffectInteractive(BOOL interactive);
UIVisualEffect *MGGlassContainerEffect(CGFloat spacing);
UIVisualEffectView *MGCreateGlassView(CGFloat radius, BOOL capsule, BOOL interactive);
void MGStyleGlassSurface(UIVisualEffectView *surface, CGFloat radius, BOOL capsule, BOOL interactive);

// Custom static photo background (resized once to screen size, zero live blur).
BOOL MGHasCustomBackground(void);
UIImage *MGCustomBackgroundImage(void);
BOOL MGSaveCustomBackgroundFromData(NSData *data, NSError **error);
void MGRemoveCustomBackground(void);
void MGUpdateWindowWallpaper(UIWindow *window);
void MGUpdateAllWallpaperDimming(CGFloat dim);

void MGInstallGlass(UIView *view);
void MGStyleHostController(UIViewController *controller);
void MGStyleHostControllerLayout(UIViewController *controller);
void MGStyleHostListSurface(UIView *view);
void MGStyleSpotifyMiniPlayer(UIView *bar);
void MGStyleSpotifyMiniPlayerContainer(UIViewController *container);
void MGStyleBar(UIView *bar);
void MGStartGlassObservers(void);
void MGStyleButton(UIButton *button);
void MGStyleHostControl(UIView *view);
void MGConfigureNavigationAppearance(UINavigationController *controller);

// Real-time repaint filters called from CALayer/CAGradientLayer hooks (O(1) fast-path when inactive).
BOOL MGShouldClearLayerColor(CALayer *layer, CGColorRef color);
NSArray *MGFilterGradientColors(CAGradientLayer *layer, NSArray *colors);

// Interactive Liquid Glass tab lens (_UILiquidLensView on iOS 26 with public fallback).
UIView *MGCreateLiquidLensView(UIView *container, UIColor *restingColor, BOOL *outNativeLens);
void MGSetLiquidLensLifted(UIView *lens, BOOL nativeLens, BOOL lifted, BOOL animated, void (^alongside)(void));
void MGUpdateLiquidLensRestingColor(UIView *lens, BOOL nativeLens, UIColor *color);
