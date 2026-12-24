#+build darwin
package pi_odin_ui

import "core:strings"
import cf "core:sys/darwin/CoreFoundation"

foreign import core_foundation "system:CoreFoundation.framework"

@(default_calling_convention = "c")
foreign core_foundation {
	CFLocaleCopyPreferredLanguages :: proc() -> cf.ArrayRef ---
}

@(private = "file")
CF_STRING_ENCODING_UTF8 :: cf.StringEncoding(0x08000100)

detect_system_preferred_languages :: proc(allocator := context.temp_allocator) -> []string {
	arr := CFLocaleCopyPreferredLanguages()
	if arr == nil {
		return nil
	}
	defer cf.Release(cf.TypeRef(arr))

	count := int(cf.ArrayGetCount(arr))
	if count <= 0 {
		return nil
	}

	out := make([dynamic]string, 0, count, allocator)
	buf: [128]u8
	for i in 0 ..< count {
		raw := cf.ArrayGetValueAtIndex(arr, cf.Index(i))
		if raw == nil do continue
		sref := cf.StringRef(raw)
		if cf.StringGetCString(sref, cstring(&buf[0]), cf.Index(len(buf)), CF_STRING_ENCODING_UTF8) {
			s := string(cstring(&buf[0]))
			if len(s) > 0 {
				append(&out, strings.clone(s, allocator))
			}
		}
	}
	return out[:]
}
