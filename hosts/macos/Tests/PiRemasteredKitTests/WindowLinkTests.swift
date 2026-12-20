// WindowLink state publication, backdrop material, and theme appearance coordination.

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

	@Test func backdropCommandsUpdateVisualEffectMaterialAndMetalOpacity() {
		let link = WindowLink()
		let fake = FakeOdinView()
		let container = OdinContainerView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
		let surface = OdinSurfaceNSView(link: link) { _, _, _ in fake }
		container.installSurface(surface)
		let window = NSWindow(
			contentRect: CGRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: .borderless, backing: .buffered, defer: false)
		defer { window.orderOut(nil) }
		window.contentView?.addSubview(container)
		link.attachSurface(surface)

		// Default vibrancy startup state: translucent metal layer + behindWindow underWindowBackground.
		#expect(!container.backdropView.isHidden)
		#expect(container.backdropView.material == .underWindowBackground)
		#expect(container.backdropView.blendingMode == .behindWindow)
		#expect(!surface.metalLayer.isOpaque)

		// Acrylic switches to hudWindow vibrancy.
		link.dispatchOdinCommand("{\"type\":\"backdrop\",\"material\":\"acrylic\"}")
		#expect(!container.backdropView.isHidden)
		#expect(container.backdropView.material == .hudWindow)
		#expect(container.backdropView.blendingMode == .behindWindow)
		#expect(!surface.metalLayer.isOpaque)
		#expect(fake.messages.last?.contains("\"backdrop\":\"acrylic\"") == true)

		// Mica maps cleanly to underWindowBackground vibrancy.
		link.dispatchOdinCommand("{\"type\":\"backdrop\",\"material\":\"mica\"}")
		#expect(!container.backdropView.isHidden)
		#expect(container.backdropView.material == .underWindowBackground)
		#expect(!surface.metalLayer.isOpaque)
		#expect(fake.messages.last?.contains("\"backdrop\":\"mica\"") == true)

		// None hides visual effect view and makes metalLayer opaque.
		link.dispatchOdinCommand("{\"type\":\"backdrop\",\"material\":\"none\"}")
		#expect(container.backdropView.isHidden)
		#expect(surface.metalLayer.isOpaque)
		#expect(fake.messages.last?.contains("\"backdrop\":\"none\"") == true)

		// Returning to vibrancy restores translucent metal layer cleanly.
		link.dispatchOdinCommand("{\"type\":\"backdrop\",\"material\":\"vibrancy\"}")
		#expect(!container.backdropView.isHidden)
		#expect(container.backdropView.material == .underWindowBackground)
		#expect(!surface.metalLayer.isOpaque)
	}

	@Test func themeProbeUpdatesBackdropAndWindowAppearance() {
		let link = WindowLink()
		let fake = FakeOdinView()
		let container = OdinContainerView(frame: CGRect(x: 0, y: 0, width: 600, height: 400))
		let surface = OdinSurfaceNSView(link: link) { _, _, _ in fake }
		container.installSurface(surface)
		let window = NSWindow(
			contentRect: CGRect(x: 0, y: 0, width: 600, height: 400),
			styleMask: .borderless, backing: .buffered, defer: false)
		defer { window.orderOut(nil) }
		window.contentView?.addSubview(container)
		link.attachSurface(surface)

		link.receiveProbeBody(["type": "theme", "resolved": "dark"])
		#expect(container.backdropView.appearance?.name == .darkAqua)
		#expect(window.appearance?.name == .darkAqua)

		link.receiveProbeBody(["type": "theme", "resolved": "light"])
		#expect(container.backdropView.appearance?.name == .aqua)
		#expect(window.appearance?.name == .aqua)

		link.pushHostFrame(to: fake)
		#expect(fake.messages.last?.contains("\"dark\":false") == true)
	}
}
}
