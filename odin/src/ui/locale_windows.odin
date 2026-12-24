#+build windows
package pi_odin_ui

import win "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"

@(private = "file")
MUI_LANGUAGE_NAME :: win.DWORD(0x8)

@(default_calling_convention = "system")
foreign kernel32 {
	GetUserPreferredUILanguages :: proc(
		dwFlags: win.DWORD,
		pulNumLanguages: ^win.ULONG,
		pwszLanguagesBuffer: win.LPWSTR,
		pcchLanguagesBuffer: ^win.ULONG,
	) -> win.BOOL ---
}

detect_system_preferred_languages :: proc(allocator := context.temp_allocator) -> []string {
	num_langs: win.ULONG = 0
	buf_len: win.ULONG = 0
	if !GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &num_langs, nil, &buf_len) || buf_len == 0 {
		return nil
	}

	buf := make([]u16, int(buf_len), context.temp_allocator)
	if !GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, &num_langs, raw_data(buf), &buf_len) {
		return nil
	}

	out := make([dynamic]string, 0, int(num_langs), allocator)
	start := 0
	for i := 0; i < int(buf_len); i += 1 {
		if buf[i] == 0 {
			if i == start {
				break // Double-NUL terminator ends the multi-string list.
			}
			if s, err := win.utf16_to_utf8(buf[start:i], allocator); err == nil && len(s) > 0 {
				append(&out, s)
			}
			start = i + 1
		}
	}
	return out[:]
}
