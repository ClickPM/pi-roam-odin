// WindowLink state publication across probe loss and rebinding.

import AppKit
import Foundation
import Testing

@testable import PiRemasteredKit

extension OnScreen {
	@Suite @MainActor struct WindowLinkTests {
	@Test func remasteredRequestSurvivesProbeLossAndLiveReenters() {
		let link = WindowLink()
		let fake = FakeOdinView()
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		let window = surfaceInWindow(surface)
		defer { window.orderOut(nil) }
		#expect(surface.odinView != nil)
		link.attachSurface(surface)

		link.receiveProbeBody(["type": "live"])
		link.setPreferredMode(remastered: true)
		#expect(link.remasteredRequested)
		#expect(fake.active)

		link.probeConnectionLost()
		#expect(link.remasteredRequested, "probe loss must not publish Classic as the user's preferred mode")
		#expect(!fake.active)

		link.receiveProbeBody(["type": "live"])
		#expect(link.remasteredRequested)
		#expect(fake.active)
	}
}
}
