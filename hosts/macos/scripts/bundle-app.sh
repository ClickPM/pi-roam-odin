#!/bin/bash
# Assembles a debug PiRemastered.app from the SwiftPM build products without launching it.

set -euo pipefail

cd "$(dirname "$0")/.."

swift build

bin_dir="$(swift build --show-bin-path)"
app="$bin_dir/PiRemastered.app"
contents="$app/Contents"
macos="$contents/MacOS"
frameworks="$contents/Frameworks"
resources="$contents/Resources"

rm -rf "$app"
mkdir -p "$macos" "$frameworks" "$resources"

cp "$bin_dir/PiRemastered" "$macos/PiRemastered"
if [[ -d "$bin_dir/Sparkle.framework" ]]; then
	ditto "$bin_dir/Sparkle.framework" "$frameworks/Sparkle.framework"
fi
if [[ -d "$bin_dir/PiKit_PiKit.bundle" ]]; then
	ditto "$bin_dir/PiKit_PiKit.bundle" "$macos/PiKit_PiKit.bundle"
	ditto "$bin_dir/PiKit_PiKit.bundle" "$resources/PiKit_PiKit.bundle"
fi

srcroot="$(pwd)"
sed "s|\$(SRCROOT)|$srcroot|g" Config/Info.plist > "$contents/Info.plist"
plutil -lint "$contents/Info.plist" >/dev/null

codesign --force --deep -s - "$app"

printf 'bundled %s\n' "$app"
