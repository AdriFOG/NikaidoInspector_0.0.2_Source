ARCHS = arm64
TARGET = iphone:clang:latest:16.0

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = NikaidoInspector

NikaidoInspector_FILES = Tweak.m
NikaidoInspector_FRAMEWORKS = Foundation UIKit
NikaidoInspector_CFLAGS = -fobjc-arc -Wall -Wextra
NikaidoInspector_USE_SUBSTRATE = 0

include $(THEOS_MAKE_PATH)/tweak.mk
