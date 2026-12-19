# macOS Zero-Fork Runtime Packaging

- **Debug**: `Config/Info.plist` sets `PiCheckout` to `$(SRCROOT)/../../vendor/pi`. Upstream `PiKit` (`P4Command.swift`) automatically launches `apps/p4/src/bin.ts` with `--conditions=source` without modifying `vendor/pi`.
- **Release**: Because upstream `apps/p4-mac/scripts/payload.sh` writes into its own directory and checks `git rev-parse HEAD`, Release builds create a temporary detached Git worktree outside `vendor/pi` (`git -C vendor/pi worktree add "$TMP_BUILD/pi" HEAD`), build the Node + `p4` runtime payload and `<sha256> <size> <path>` `Contents/Resources/runtime/MANIFEST` there, bundle `libpi_odin.a`, sign with `com.clickpm.pi-roam-odin`, and remove the temporary worktree—keeping `vendor/pi` 100% clean.
