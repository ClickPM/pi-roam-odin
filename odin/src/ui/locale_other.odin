#+build !darwin
#+build !windows
package pi_odin_ui

detect_system_preferred_languages :: proc(allocator := context.temp_allocator) -> []string {
	_ = allocator
	return nil
}
