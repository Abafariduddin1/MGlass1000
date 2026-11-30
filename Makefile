TARGET := iphone:clang:latest:14.0
ARCHS := arm64
export TARGET_CODESIGN = true

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MangaGlass
MangaGlass_FILES = Tweak.x MGOfflineCapture.m MGTrackRecording.m MGCaptureRules.c MGMusicViewController.m MGSongStore.m MGSongPlayer.m MGSongEffects.c MGSettings.m MGColorPicker.m MGGlass.m MGCloudClient.m MGPageProvider.m MangaViewController.m MGFileViewController.m MGEpubBook.m MGArchive.c MGReaderGeometry.c
MGOfflineCapture.m_CFLAGS = -Wno-deprecated-declarations
MangaGlass_CFLAGS = -Wall -Wextra
MangaGlass_OBJCFLAGS = -fobjc-arc
MangaGlass_FRAMEWORKS = ReplayKit MediaPlayer Network AudioToolbox UIKit Foundation CoreGraphics QuartzCore PDFKit ImageIO CoreImage WebKit AVKit AVFoundation CoreMedia QuickLook UniformTypeIdentifiers
MangaGlass_LIBRARIES = z
MangaGlass_LDFLAGS = -Wl,-headerpad_max_install_names

include $(THEOS_MAKE_PATH)/tweak.mk
