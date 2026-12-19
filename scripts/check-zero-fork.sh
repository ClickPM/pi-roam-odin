#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

echo "[1/3] Checking read-only vendor/pi submodule..."
if [[ ! -e "vendor/pi/.git" ]]; then
	echo "ERROR: vendor/pi submodule is not initialized. Run: git submodule update --init --depth 1" >&2
	exit 1
fi

if ! git -C vendor/pi diff --quiet || ! git -C vendor/pi diff --cached --quiet; then
	echo "ERROR: vendor/pi contains modified tracked files! Zero-fork invariant violated." >&2
	git -C vendor/pi status --short >&2
	exit 1
fi

UNTRACKED="$(git -C vendor/pi status --porcelain)"
if [[ -n "$UNTRACKED" ]]; then
	echo "ERROR: vendor/pi is not clean (untracked or modified entries present):" >&2
	echo "$UNTRACKED" >&2
	exit 1
fi

UPSTREAM_SHA="$(git -C vendor/pi rev-parse HEAD)"
echo "      OK — vendor/pi is 100% clean at $UPSTREAM_SHA"

echo "[2/3] Validating Odin C ABI header (odin/abi/pi_odin.h)..."
if command -v clang >/dev/null 2>&1; then
	clang -x c-header -fsyntax-only -std=c11 -Wall -Wextra -Wpedantic odin/abi/pi_odin.h
	clang++ -x c++-header -fsyntax-only -std=c++20 -Wall -Wextra -Wpedantic odin/abi/pi_odin.h
	echo "      OK — C11 and C++20 header checks passed"
else
	echo "      SKIP — clang not installed on this runner"
fi

echo "[3/3] Validating plugin manifest & layout (plugin/)..."
for req in plugin/plugin.json plugin/package.json plugin/plugin.ts plugin/contract.ts plugin/server.ts plugin/web.tsx plugin/README.md; do
	if [[ ! -f "$req" ]]; then
		echo "ERROR: Missing required plugin file: $req" >&2
		exit 1
	fi
done
echo "      OK — plugin layout verified"
