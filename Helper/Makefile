export ARCHS = arm64
export TARGET = iphone:clang:latest:15.0

include $(THEOS)/makefiles/common.mk

TOOL_NAME = battmon

battmon_FILES = main.m BPBatteryReader.m BPProcessMonitor.m BPTweakInspector.m BPTweakManager.m BPLaunchDaemonInspector.m BPCrashAnalyzer.m BPPowerlogReader.m BPStandbyReader.m
battmon_CFLAGS = -fobjc-arc -I../Shared -Wall -Wno-unused-function
battmon_FRAMEWORKS = Foundation
battmon_LIBRARIES = sqlite3
battmon_CODESIGN_FLAGS = -Sentitlements.plist
battmon_INSTALL_PATH = /usr/bin

include $(THEOS_MAKE_PATH)/tool.mk
