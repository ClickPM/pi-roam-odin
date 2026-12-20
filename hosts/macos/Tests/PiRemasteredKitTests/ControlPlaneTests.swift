// Control-plane decode and encode coverage.

import CoreGraphics
import Foundation
import Testing

@testable import PiRemasteredKit

@Suite struct ControlPlaneTests {
	@Test func probeMessagesDecode() {
		#expect(ControlPlane.decodeProbe(body: ["type": "live"]) == .live)
		#expect(ControlPlane.decodeProbe(body: ["type": "route", "entry": "/w/a?x=1"]) == .route(entry: "/w/a?x=1"))
		#expect(ControlPlane.decodeProbe(body: ["type": "theme", "resolved": "dark"]) == .theme(resolved: "dark"))
		#expect(ControlPlane.decodeProbe(body: ["type": "ticket", "url": "/x/stream?token=1"]) == .ticket(url: "/x/stream?token=1"))
		#expect(ControlPlane.decodeProbe(body: ["type": "toggle"]) == .toggle)
		#expect(ControlPlane.decodeProbe(body: ["type": "painted"]) == .painted)
		let areas = ControlPlane.decodeProbe(body: [
			"type": "areas", "insets": [52.0, 0.0, 0.0, 0.0], "titlebar": [0.0, 0.0, 800.0, 52.0], "dpr": 2.0,
		])
		#expect(areas == .areas(insets: [52, 0, 0, 0], titlebar: CGRect(x: 0, y: 0, width: 800, height: 52), dpr: 2))
	}

	@Test func malformedProbeMessagesAreIgnored() {
		#expect(ControlPlane.decodeProbe(body: [:]) == nil)
		#expect(ControlPlane.decodeProbe(body: ["type": "route"]) == nil)
		#expect(ControlPlane.decodeProbe(body: ["type": "unknown"]) == nil)
		#expect(ControlPlane.decodeProbe(body: "live") == nil)
	}

	@Test func odinCommandsDecode() {
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"navigate\",\"entry\":\"/w/a\",\"replace\":true}") == .navigate(entry: "/w/a", replace: true))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"toggle\"}") == .toggle)
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"fallback\",\"reason\":\"bad\"}") == .fallback(reason: "bad"))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"backdrop\",\"material\":\"none\"}") == .backdrop(material: "none"))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"theme\",\"dark\":false}") == .theme(dark: false))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"theme\",\"resolved\":\"dark\"}") == .theme(dark: true))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"modal\",\"open\":true}") == .modal(open: true))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"wakeup\",\"delayMs\":200}") == .wakeup(delayMs: 200))
		#expect(ControlPlane.decodeOdinCommand("{\"type\":\"other\"}") == .unknown(type: "other"))
		#expect(ControlPlane.decodeOdinCommand("not json") == .malformed)
	}

	@Test func hostFrameAndReserializationRoundTrip() throws {
		let frame = ControlPlane.encodeHostFrame(dark: true, backdrop: "vibrancy")
		let object = try JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any]
		#expect(object?["type"] as? String == "host")
		#expect(object?["platform"] as? String == "macos")
		#expect(object?["dark"] as? Bool == true)
		let source: [String: Any] = ["type": "live"]
		let serialized = try #require(ControlPlane.reserializeJSON(source))
		#expect((try JSONSerialization.jsonObject(with: Data(serialized.utf8)) as? [String: Any])?["type"] as? String == "live")
	}
}
