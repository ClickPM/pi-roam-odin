#!/usr/bin/env bash
set -euo pipefail

# Type-checks the Windows target (`-target:windows_amd64`) from macOS/Linux using a temporary
# `ODIN_ROOT` overlay that symlinks the real Odin installation and provides empty `.lib` stubs
# for `vendor/stb` and `vendor/wgpu` (since `#exists` resolves real paths).
# Does not modify the host Odin installation.

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REAL_ODIN_ROOT="$(odin root)"
REAL_ODIN_ROOT="${REAL_ODIN_ROOT%/}"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/pi-odin-winroot.XXXXXX")"
trap 'rm -rf "$TMP_ROOT"' EXIT

for entry in "$REAL_ODIN_ROOT"/*; do
	base="$(basename "$entry")"
	if [[ "$base" == "vendor" ]]; then
		continue
	fi
	ln -s "$entry" "$TMP_ROOT/$base"
done

mkdir -p "$TMP_ROOT/vendor"
for entry in "$REAL_ODIN_ROOT/vendor"/*; do
	base="$(basename "$entry")"
	if [[ "$base" == "stb" || "$base" == "wgpu" ]]; then
		continue
	fi
	ln -s "$entry" "$TMP_ROOT/vendor/$base"
done

# Copy `vendor/stb` and `vendor/wgpu` instead of symlinking so `#exists` checks see real paths.
cp -R "$REAL_ODIN_ROOT/vendor/stb" "$TMP_ROOT/vendor/stb"
cp -R "$REAL_ODIN_ROOT/vendor/wgpu" "$TMP_ROOT/vendor/wgpu"

mkdir -p "$TMP_ROOT/vendor/stb/lib"
for lib in \
	stb_image \
	stb_image_resize2 \
	stb_image_write \
	stb_rect_pack \
	stb_sprintf \
	stb_truetype \
	stb_vorbis; do
	: > "$TMP_ROOT/vendor/stb/lib/${lib}.lib"
done

mkdir -p "$TMP_ROOT/vendor/wgpu/lib/wgpu-windows-x86_64-msvc-release/lib"
: > "$TMP_ROOT/vendor/wgpu/lib/wgpu-windows-x86_64-msvc-release/lib/wgpu_native.lib"

cd "$REPO_ROOT"
ODIN_ROOT="$TMP_ROOT" odin check odin/src -no-entry-point -target:windows_amd64
