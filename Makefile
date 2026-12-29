# Build ctlte_ims.dylib for iOS 9.3.4 (arm64)
#
# Usage:
#   make
#   make clean
#
# Requires a macOS host with Xcode's iPhoneOS SDK and clang.
# The resulting dylib is written to build/ctlte_ims.dylib.

TARGET := ctlte_ims.dylib
BUILD_DIR := build
SRC := src/ctlte_ims.c

# Fall back to the standard Xcode SDK path if xcrun has no active iPhoneOS SDK.
SDK ?= $(shell xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
ifeq ($(strip $(SDK)),)
SDK := /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk
endif

CC ?= clang
ARCH ?= arm64
IOS_MIN ?= 9.0
CFLAGS ?= -O2 -fPIC
LDFLAGS ?= -dynamiclib -undefined dynamic_lookup

.PHONY: all clean
all: $(BUILD_DIR)/$(TARGET)

$(BUILD_DIR)/$(TARGET): $(SRC)
	@mkdir -p $(BUILD_DIR)
	$(CC) -target $(ARCH)-apple-ios$(IOS_MIN) -isysroot "$(SDK)" $(CFLAGS) $(LDFLAGS) -o $@ $<
	@echo "Built $@"

clean:
	rm -rf $(BUILD_DIR)
