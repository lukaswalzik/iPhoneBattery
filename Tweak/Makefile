export ARCHS = arm64 arm64e
export TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = BatteryPulseTweak

BatteryPulseTweak_FILES = Tweak.x
BatteryPulseTweak_CFLAGS = -fobjc-arc -I../Shared -Wall -Wno-unused-function
BatteryPulseTweak_FRAMEWORKS = Foundation UIKit CoreGraphics QuartzCore

include $(THEOS_MAKE_PATH)/tweak.mk
