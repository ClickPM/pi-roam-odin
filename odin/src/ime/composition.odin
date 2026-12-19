package pi_odin_ime

// Pre-edit composition state driven by `NSTextInputClient` (macOS) and
// `CoreTextServicesManager` / `CoreTextEditContext` (WinUI 3).

Composition :: struct {
	active:    bool,
	marked:    string,
	sel_start: i32,
	sel_len:   i32,
}
