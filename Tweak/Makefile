export TARGET = iphone:clang:16.5:15.0
export ARCHS = arm64
export DEBUG = 0
export FINALPACKAGE = 1
# Keep compiler and Logos warnings non-fatal so SDK deprecations never block a build.
export GO_EASY_ON_ME = 1

THEOS_MAKE_PATH := $(THEOS)/makefiles
include $(THEOS)/makefiles/common.mk

TWEAK_NAME = Voltage
INSTALL_TARGET_PROCESSES = Roblox

VOLTAGE_VERSION ?= 1.0.0
VOLTAGE_BUILD ?= 1

Voltage_FILES = Voltage.xm \
	$(wildcard Core/*.m) \
	$(wildcard Engine/*.m) \
	Engine/VLTLuaHost.c \
	Vendor/fishhook/fishhook.c \
	$(wildcard UI/*.m)

Voltage_FRAMEWORKS = UIKit Foundation QuartzCore CoreGraphics WebKit
Voltage_LDFLAGS = -F$(THEOS_PROJECT_DIR)/../Frameworks -framework Lua
Voltage_CFLAGS = -fobjc-arc -Wno-deprecated-declarations \
	-I$(THEOS_PROJECT_DIR) \
	-I$(THEOS_PROJECT_DIR)/Core \
	-I$(THEOS_PROJECT_DIR)/Engine \
	-I$(THEOS_PROJECT_DIR)/UI \
	-I$(THEOS_PROJECT_DIR)/Vendor/fishhook \
	-I$(THEOS_PROJECT_DIR)/../Frameworks/Lua.framework/Headers \
	-DVOLTAGE_VERSION=\"$(VOLTAGE_VERSION)\" \
	-DVOLTAGE_BUILD=\"$(VOLTAGE_BUILD)\"

include $(THEOS_MAKE_PATH)/tweak.mk
