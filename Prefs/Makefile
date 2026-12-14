include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = GlobalEQPrefs

GlobalEQPrefs_FILES = GEQRootListController.m ../Shared/GEQPrefsBridge.m ../Shared/geq_settings.c
GlobalEQPrefs_FRAMEWORKS = UIKit
GlobalEQPrefs_PRIVATE_FRAMEWORKS = Preferences
GlobalEQPrefs_INSTALL_PATH = /Library/PreferenceBundles
GlobalEQPrefs_CFLAGS = -fobjc-arc -Wall -Werror

include $(THEOS_MAKE_PATH)/bundle.mk
