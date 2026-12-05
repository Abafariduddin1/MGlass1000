#pragma once
#import <UIKit/UIKit.h>

// Idempotent, touch-transparent materials. No layout hooks or recursive re-layout.
BOOL MGUseNativeLiquidGlass(void);
UIVisualEffect *MGGlassEffect(void);
UIVisualEffect *MGGlassEffectInteractive(BOOL interactive);
UIVisualEffect *MGGlassContainerEffect(CGFloat spacing);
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
void MGStyleHostListSurface(UIView *view);
void MGStyleBar(UIView *bar);
void MGStartGlassObservers(void);
void MGStyleButton(UIButton *button);
void MGStyleHostControl(UIView *view);
void MGConfigureNavigationAppearance(UINavigationController *controller);
