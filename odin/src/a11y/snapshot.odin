package pi_odin_a11y

// Semantic node snapshot exported across `pi_odin_view_a11y_snapshot` so the host shell can
// materialize `NSAccessibilityElement` (macOS) and `AutomationPeer` (WinUI 3) trees.

Role :: enum u32 {
	Group      = 1,
	Button     = 2,
	Text_Input = 3,
	List       = 4,
	List_Item  = 5,
	Static     = 6,
}

Node :: struct {
	id:     u64,
	parent: u64,
	role:   Role,
	x, y:   f32,
	w, h:   f32,
}
