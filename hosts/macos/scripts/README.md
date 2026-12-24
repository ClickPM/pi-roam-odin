# macOS Zero-Fork Runtime Packaging

## Dual-mode Odin linking

`Package.swift` chooses the link mode when the SwiftPM manifest is evaluated:

- If `<repo>/odin/build/libpi_odin.a` exists, `CPiOdin` compiles as empty translation units, links that archive, and the host runs in **static** mode.
- Otherwise `Sources/CPiOdin/shim.c` and `shim_metal.m` provide the ABI-v1 stand-in engine and Swift targets are compiled with `PI_ODIN_SHIM`.
- Set `PI_ODIN_LIB_DIR=/path/containing/libpi_odin.a` to select another static-library directory.

SwiftPM caches manifest evaluation. After `libpi_odin.a` appears, disappears, or `PI_ODIN_LIB_DIR` changes, force re-evaluation with:

```sh
swift build --manifest-cache none
swift test --manifest-cache none
```

The same option is needed for the static-mode proof; without it SwiftPM can reuse the previous manifest result.

## Debug

`Config/Info.plist` sets `PiCheckout` to `$(SRCROOT)/../../vendor/pi`. Upstream `PiKit` (`PiRoamCommand.swift`) automatically launches `apps/roam/src/bin.ts` with `--conditions=source` without modifying `vendor/pi`.

Build and test:

```sh
swift build
swift test
```

Assemble a debug app bundle:

```sh
bash scripts/bundle-app.sh
```

The script writes `.build/out/Products/Debug/PiRemastered.app`, copies the executable, `Sparkle.framework`, and `PiKit_PiKit.bundle`, substitutes the absolute source path for `$(SRCROOT)`, lints the plist, and ad-hoc signs the bundle. It does not launch the app.

## Release

Because upstream `apps/roam-mac/scripts/payload.sh` writes into its own directory and checks `git rev-parse HEAD`, Release builds create a temporary detached Git worktree outside `vendor/pi` (`git -C vendor/pi worktree add "$TMP_BUILD/pi" HEAD`), build the Node + `pi-roam` runtime payload and `<sha256> <size> <path>` `Contents/Resources/runtime/MANIFEST` there, bundle `libpi_odin.a`, sign with `com.clickpm.pi-roam-odin`, and remove the temporary worktree—keeping `vendor/pi` 100% clean.
