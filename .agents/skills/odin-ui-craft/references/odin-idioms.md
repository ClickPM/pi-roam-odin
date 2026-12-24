# Idiomatic Odin & Toolchain Reference for Native UI

Concise engineering guardrails distilled for Odin UI codebases (`core:`, `vendor:wgpu`, C ABI host shells). Load this reference when touching allocators, compiler/vendor bindings, FFI callbacks, or tests.

---

## 1. Active Compiler Distribution as Primary Truth

Odin evolves quickly; remembered syntax or web snippets from older releases can mismatch the installed compiler and `vendor:` bindings (especially `vendor:wgpu`).

1. **Inspect the active toolchain first**:
   ```text
   odin version
   odin root
   odin doc <collection:package> -short
   ```
2. **Verify exact APIs locally under `<odin-root>`**:
   - `core:` standard packages: `<odin-root>/core/<pkg>/`
   - `vendor:` bindings (e.g., `wgpu`, `stb/truetype`): `<odin-root>/vendor/<pkg>/`
   - Runtime & intrinsics: `<odin-root>/base/`
   - For foreign bindings (`vendor:wgpu`, Win32, Darwin/Metal), always trust the installed Odin declaration over upstream C/WGPU documentation—enum names, struct layouts, and ownership differ.
3. **When uncertain, compile a tiny disposable probe** outside the repository (in system temp dir) with `odin check <temp-probe> -vet` and delete it afterwards. Compiler diagnostics beat guesswork.

---

## 2. Frame-Scoped Memory & Allocator Discipline

Memory bugs in Odin UI come from mixing lifetimes, freeing with the wrong allocator, or churning the general heap every frame.

### Lifetime Tiers for Native UI

| Data Lifetime | Allocator Choice | Pattern |
| :--- | :--- | :--- |
| **Per-frame scratch** (formatted labels, wrapped text slices, temp sort arrays, frame command staging) | `context.temp_allocator` or a dedicated frame `virtual.Arena` | Allocate freely during frame build; reclaim in O(1) via `free_all(context.temp_allocator)` or `virtual.arena_free_all(&frame_arena)` at frame boundary. **Never `strings.clone` into a heap array and `delete` one-by-one every frame** when an arena or temp allocator fits. |
| **Retained across frames** (`UI_Box` cache, theme catalog, glyph atlas, stream store, user text buffers) | Explicit persistent allocator (`context.allocator` or dedicated subsystem arena) | Owned by a clearly named struct with matching `*_init` / `*_destroy` procedures. Never store pointers to temp/frame-arena memory inside retained structs without cloning to the persistent allocator. |
| **Debug / Test leak detection** | `mem.Tracking_Allocator` (automatically active in `odin test`) | Catch every leak and bad free in unit tests before shipping. |

### Naming & Scoped Override Conventions

- Follow Odin's allocation prefix convention: `t`-prefix (`fmt.tprintf`, `strings.clone(..., context.temp_allocator)`) signals temp/frame lifetime; `a`-prefix (`fmt.aprintf`) signals persistent heap ownership.
- Prefer passing trailing `allocator := context.allocator` for single calls; use scoped `context.allocator = ...` only when redirecting an entire subsystem call tree.
- Pair acquisition with `defer` cleanup immediately after success. Remember `defer` runs at lexical scope exit, not procedure exit.

---

## 3. Idiomatic Odin Patterns for UI Code

- **Naming & Formatting**: `Ada_Case` for types/enums, `snake_case` for procs/variables/imports, `SCREAMING_SNAKE_CASE` for constants, tabs for indentation (`-vet-tabs`). Match surrounding file style.
- **Visibility**: Everything in a package is exported by default. Mark internal helpers `@(private)` (package-local) or `@(private="file")` so package APIs stay clean.
- **No Hidden Methods**: Write `foo_do_thing(f: ^Foo, ...)` with the subject pointer first.
- **Type Safety via `distinct` and `bit_set`**:
  - Use `distinct` types for IDs or coordinate units when mixing them would be a subtle bug (e.g., `UI_Key`, logical dp vs physical px).
  - Use `enum` + `bit_set[Flag; u32/u64]` for widget flags (`if .Hoverable in box.flags`), never raw bitmask integers.
- **Exhaustive `switch` & `union`**:
  - Let the compiler enforce exhaustiveness on `enum` and `union` switches; use `#partial switch` only when skipping variants is intentional.
- **Error Handling**:
  - Use `or_return` / `or_else` and follow each package's multi-return `(val, ok)` or `(val, err)` convention.

---

## 4. C ABI & Native Host Callback Safety

When Odin runs embedded inside a Swift (macOS) or C#/WinUI 3 (Windows) host shell:

1. **Always restore `context` in `proc "c"` entry points**:
   - C-calling-convention procedures receive no Odin `context`. Restore `context = runtime.default_context()` (or the stored `engine.ctx` / `view.ctx`) as the very first statement before touching allocators, maps, dynamic arrays, or `fmt`.
2. **`string` vs `cstring` Ownership**:
   - Never assume an Odin `string` is NUL-terminated when crossing C ABI. Check slice length, copy/terminate explicitly when required, and never retain pointers into transient host buffers past the callback return.
3. **Preserve Build Tags & Platform Suffixes**:
   - Keep `*_windows.odin`, `*_darwin.odin`, `*_other.odin` and `when ODIN_OS == ...` guards intact so cross-platform builds (`windows` + `darwin`) stay unbroken.

---

## 5. Verification & Leak-Check Gate

Run the narrowest check after each logical edit, then full tests before finishing:

```text
odin check <package-dir> -no-entry-point -vet
odin test <package-dir>
```

- Prefer `testing.expect_value(t, got, expected)` in `@(test)` procedures for clear failure diagnostics.
- Because `odin test` wraps every test in a `Tracking_Allocator`, **zero leaks and zero bad frees in `odin test`** is a hard merge requirement.
- Check project-specific build scripts (`odin/build.ps1`, `odin/Makefile`, `scripts/check-zero-fork.*`) and run them when ABI, shaders, or exports change.
