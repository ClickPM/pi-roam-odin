import AppKit
import QuartzCore
import SwiftUI

/// Layer-backed `NSView` hosting a plain `CAMetalLayer` (never `MTKView`, which competes with
/// `wgpu` for drawable scheduling). Coordinates `presentsWithTransaction` during live resize and
/// implements `NSTextInputClient` for native macOS CJK input method candidate positioning.
struct OdinSurface: NSViewRepresentable {
	let link: WindowLink

	func makeNSView(context: Context) -> OdinSurfaceNSView {
		OdinSurfaceNSView(link: link)
	}

	func updateNSView(_ nsView: OdinSurfaceNSView, context: Context) {
		nsView.setEngineActive(link.odinShown)
	}
}

@MainActor
final class OdinSurfaceNSView: NSView {
	private weak var link: WindowLink?
	private let metalLayer = CAMetalLayer()

	init(link: WindowLink) {
		self.link = link
		super.init(frame: .zero)
		wantsLayer = true
		layer = metalLayer
		layerContentsRedrawPolicy = .duringViewResize
		metalLayer.isOpaque = true
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) {
		fatalError("init(coder:) has not been implemented")
	}

	override var acceptsFirstResponder: Bool { true }
	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
	override var mouseDownCanMoveWindow: Bool { false }

	func setEngineActive(_ active: Bool) {
		if active {
			window?.makeFirstResponder(self)
		}
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		if let scale = window?.backingScaleFactor {
			metalLayer.contentsScale = scale
		}
	}

	override func viewWillStartLiveResize() {
		super.viewWillStartLiveResize()
		// Prevents Core Animation / Metal border lag during interactive window edge resize.
		metalLayer.presentsWithTransaction = true
	}

	override func viewDidEndLiveResize() {
		super.viewDidEndLiveResize()
		metalLayer.presentsWithTransaction = false
	}
}
