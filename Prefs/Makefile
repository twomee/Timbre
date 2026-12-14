include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = TimbrePrefs

TimbrePrefs_FILES = GEQRootListController.m ../Shared/TMBPublisher.m ../Shared/TMBStore.m ../Shared/TMBOutput.m ../Shared/TMBOutputs.m ../Shared/TMBPaneSupport.m ../Shared/TMBDiagnostics.m ../Shared/TMBStatusProbe.m ../Shared/geq_settings.c ../Shared/geq_publish.c \
	../Shared/geq_wire.c ../Shared/geq_dsp.c ../Shared/geq_device.c ../Shared/geq_profile.c ../Shared/geq_chain.c ../Shared/geq_status.c ../Shared/geq_cpu.c
TimbrePrefs_FRAMEWORKS = UIKit
TimbrePrefs_PRIVATE_FRAMEWORKS = Preferences
TimbrePrefs_INSTALL_PATH = /Library/PreferenceBundles
TimbrePrefs_CFLAGS = -fobjc-arc -Wall -Werror

include $(THEOS_MAKE_PATH)/bundle.mk
