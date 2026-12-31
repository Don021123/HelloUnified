THEOS_PACKAGE_SCHEME = roothide
ARCHS = arm64e
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = HelloUnifiedPrefs
HelloUnifiedPrefs_FILES = HURootListController.m
HelloUnifiedPrefs_INSTALL_PATH = /Library/PreferenceBundles
HelloUnifiedPrefs_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore
HelloUnifiedPrefs_PRIVATE_FRAMEWORKS = Preferences
HelloUnifiedPrefs_LIBRARIES = roothide
HelloUnifiedPrefs_CFLAGS = -fobjc-arc -I../common -Wno-deprecated-declarations -Wno-undeclared-selector

include $(THEOS_MAKE_PATH)/bundle.mk
