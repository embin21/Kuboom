TARGET := iphone:clang:latest:15.0
ARCHS = arm64

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = KuboomMenu
KuboomMenu_FILES = Tweak.xm
KuboomMenu_CFLAGS = -fobjc-arc
KuboomMenu_FRAMEWORKS = UIKit Foundation

include $(THEOS_MAKE_PATH)/tweak.mk
