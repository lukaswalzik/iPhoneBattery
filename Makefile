export THEOS_PACKAGE_SCHEME = rootless
export TARGET = iphone:clang:latest:15.0

INSTALL_TARGET_PROCESSES = SpringBoard

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += Helper Tweak App

include $(THEOS_MAKE_PATH)/aggregate.mk

before-package::
	chmod 0755 $(THEOS_STAGING_DIR)/DEBIAN/postinst $(THEOS_STAGING_DIR)/DEBIAN/postrm 2>/dev/null || true
