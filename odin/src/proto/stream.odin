package pi_odin_proto

// Stream Data Plane v1 (`/x/clickpm.odin/stream`) & In-Window Control Plane (`pi-odin`)
// Wire structures correspond 1:1 with `docs/protocol.md`.

PROTOCOL_VERSION :: 1

Hello_Frame :: struct {
	kind: string, // "hello"
	v:    int,    // 1
	p4:   string, // running @earendil-works/p4 server version
}

Safe_Areas :: struct {
	inset_top:    f32,
	inset_right:  f32,
	inset_bottom: f32,
	inset_left:   f32,
	titlebar_x:   f32,
	titlebar_y:   f32,
	titlebar_w:   f32,
	titlebar_h:   f32,
	dpr:          f32,
}
