export ARCHS = arm64
export TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = BatteryPulse

BatteryPulse_FILES = Bridge/BPRootRunner.m $(wildcard Sources/*.swift Sources/*/*.swift)
BatteryPulse_FRAMEWORKS = Foundation UIKit SwiftUI
BatteryPulse_CFLAGS = -fobjc-arc -I../Shared -Wall -Wno-unused-function
BatteryPulse_SWIFTFLAGS = -I../Shared
BatteryPulse_CODESIGN_FLAGS = -Sentitlements.plist
BatteryPulse_INSTALL_PATH = /Applications

include $(THEOS_MAKE_PATH)/application.mk
