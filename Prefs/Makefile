include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = TimbrePrefs

TimbrePrefs_FILES = GEQRootListController.m ../Shared/GEQPrefsBridge.m ../Shared/geq_settings.c ../Shared/geq_publish.c
TimbrePrefs_FRAMEWORKS = UIKit
TimbrePrefs_PRIVATE_FRAMEWORKS = Preferences
TimbrePrefs_INSTALL_PATH = /Library/PreferenceBundles
TimbrePrefs_CFLAGS = -fobjc-arc -Wall -Werror

include $(THEOS_MAKE_PATH)/bundle.mk
