THEOS_PACKAGE_SCHEME = roothide
TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
SUBPROJECTS = Hook

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = TranslateJB

TranslateJB_FILES = main.m AppDelegate.m \
	Localization.m Appearance.m \
	RootViewController.m SettingsViewController.m \
	Translator.m Processing.m FileKind.m Scripts.m Glossary.m \
	Packager.m Tweaker.m EngineStore.m PackagesViewController.m tj_core.c tj_xz.c tj_lzma.c tj_zip.c \
	vendor/xz/xz_crc32.c vendor/xz/xz_dec_bcj.c \
	vendor/xz/xz_dec_lzma2.c vendor/xz/xz_dec_stream.c
TranslateJB_FRAMEWORKS = UIKit Foundation
TranslateJB_LIBRARIES = z
TranslateJB_CFLAGS = -fobjc-arc -Wno-deprecated-declarations
TranslateJB_CODESIGN_FLAGS = -STranslateJB.entitlements

include $(THEOS_MAKE_PATH)/application.mk
include $(THEOS_MAKE_PATH)/aggregate.mk

internal-stage::
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Applications/TranslateJB.app"$(ECHO_END)
	$(ECHO_NOTHING)cp Info.plist "$(THEOS_STAGING_DIR)/Applications/TranslateJB.app/Info.plist"$(ECHO_END)
	$(ECHO_NOTHING)cp AppIcon60x60@2x.png "$(THEOS_STAGING_DIR)/Applications/TranslateJB.app/AppIcon60x60@2x.png"$(ECHO_END)
	$(ECHO_NOTHING)if [ -f "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/TJHook.dylib" ]; then cp "$(THEOS_STAGING_DIR)/Library/MobileSubstrate/DynamicLibraries/TJHook.dylib" "$(THEOS_STAGING_DIR)/Applications/TranslateJB.app/TJHook.dylib"; fi$(ECHO_END)
	$(ECHO_NOTHING)mkdir -p "$(THEOS_STAGING_DIR)/Library/TranslateJB/Dictionaries"$(ECHO_END)
	$(ECHO_NOTHING)chmod 777 "$(THEOS_STAGING_DIR)/Library/TranslateJB" "$(THEOS_STAGING_DIR)/Library/TranslateJB/Dictionaries"$(ECHO_END)
