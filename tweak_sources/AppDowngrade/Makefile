ARCHS = arm64 arm64e

TARGET := iphone:clang:latest:16.0
INSTALL_TARGET_PROCESSES = SpringBoard

THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = AppDowngrade

AppDowngrade_FILES = Tweak.x
AppDowngrade_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/tweak.mk
