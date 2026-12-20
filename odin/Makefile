# macOS static archive build (`libpi_odin.a`) — avoids dylib rpath & code-signing friction inside PiRemastered.app
ODIN ?= odin
OUT_DIR ?= build
CONFIG ?= Release

ifeq ($(CONFIG),Debug)
	OPT_FLAG := -debug
else
	OPT_FLAG := -o:speed
endif

WGPU_TYPE ?= release

UNAME_S := $(shell uname -s)
UNAME_M := $(shell uname -m)
ifeq ($(UNAME_M),arm64)
	WGPU_ARCH := aarch64
else
	WGPU_ARCH := x86_64
endif

ODIN_ROOT := $(patsubst %/,%,$(shell $(ODIN) root))
SRCS := $(shell find src -type f \( -name '*.odin' -o -name '*.wgsl' \)) ../docs/design-tokens.json

.PHONY: all clean check-abi test visual-review

all: check-abi $(OUT_DIR)/libpi_odin.a

check-abi:
	clang -x c-header -fsyntax-only -std=c11 -Wall -Wextra -Wpedantic abi/pi_odin.h
	clang++ -x c++-header -fsyntax-only -std=c++20 -Wall -Wextra -Wpedantic abi/pi_odin.h

test:
	$(ODIN) test src -all-packages -define:ODIN_TEST_THREADS=1

visual-review:
	@mkdir -p $(OUT_DIR) ../.artifacts/visual-review
	$(ODIN) build tools/visual_review -out:$(OUT_DIR)/visual_review $(OPT_FLAG)
	$(OUT_DIR)/visual_review --out ../.artifacts/visual-review

# Builds Odin core static archive and merges vendor static archives (`libwgpu_native.a`,
# `stb_truetype.a`, `stb_rect_pack.a`) on macOS via `libtool -static` so SwiftPM links `-lpi_odin`
# cleanly alongside Metal / QuartzCore / Foundation / CoreFoundation frameworks.
$(OUT_DIR)/libpi_odin.a: $(SRCS)
	@mkdir -p $(OUT_DIR)
	$(ODIN) build src -build-mode:static -out:$(OUT_DIR)/libpi_odin_core.a $(OPT_FLAG)
	@if [ "$(UNAME_S)" = "Darwin" ]; then \
		WGPU_LIB="$(ODIN_ROOT)/vendor/wgpu/lib/wgpu-macos-$(WGPU_ARCH)-$(WGPU_TYPE)/lib/libwgpu_native.a"; \
		STB_TT_LIB="$(ODIN_ROOT)/vendor/stb/lib/darwin/stb_truetype.a"; \
		STB_RP_LIB="$(ODIN_ROOT)/vendor/stb/lib/darwin/stb_rect_pack.a"; \
		MERGE_LIBS="$(OUT_DIR)/libpi_odin_core.a"; \
		if [ -f "$$WGPU_LIB" ]; then MERGE_LIBS="$$MERGE_LIBS $$WGPU_LIB"; else echo "warning: $$WGPU_LIB not found; link wgpu_native separately"; fi; \
		if [ -f "$$STB_TT_LIB" ]; then MERGE_LIBS="$$MERGE_LIBS $$STB_TT_LIB"; fi; \
		if [ -f "$$STB_RP_LIB" ]; then MERGE_LIBS="$$MERGE_LIBS $$STB_RP_LIB"; fi; \
		libtool -static -o $(OUT_DIR)/libpi_odin.a $$MERGE_LIBS; \
		rm -f $(OUT_DIR)/libpi_odin_core.a; \
	else \
		mv $(OUT_DIR)/libpi_odin_core.a $(OUT_DIR)/libpi_odin.a; \
	fi

clean:
	rm -rf $(OUT_DIR)
