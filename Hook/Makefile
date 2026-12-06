TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = TJHook
TJHook_FILES = TJHook.m
TJHook_FRAMEWORKS = UIKit CoreText Foundation
TJHook_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk
