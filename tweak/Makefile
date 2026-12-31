THEOS_PACKAGE_SCHEME = roothide
ARCHS = arm64e
TARGET := iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = HelloUnified
HelloUnified_FILES = Tweak.x
HelloUnified_CFLAGS = -fobjc-arc -I../common -Wno-deprecated-declarations -Wno-undeclared-selector
HelloUnified_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore
HelloUnified_LIBRARIES = roothide

include $(THEOS_MAKE_PATH)/tweak.mk
