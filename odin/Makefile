# macOS static archive build (`libpi_odin.a`) — avoids dylib rpath & code-signing friction inside PiRemastered.app
ODIN ?= odin
OUT_DIR ?= build

.PHONY: all clean check-abi

all: check-abi $(OUT_DIR)/libpi_odin.a

check-abi:
	clang -x c-header -fsyntax-only -std=c11 -Wall -Wextra -Wpedantic abi/pi_odin.h
	clang++ -x c++-header -fsyntax-only -std=c++20 -Wall -Wextra -Wpedantic abi/pi_odin.h

$(OUT_DIR)/libpi_odin.a: src/*.odin
	@mkdir -p $(OUT_DIR)
	$(ODIN) build src -build-mode:static -out:$(OUT_DIR)/libpi_odin.a -o:speed

clean:
	rm -rf $(OUT_DIR)
