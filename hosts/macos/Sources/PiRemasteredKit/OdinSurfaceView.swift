// Metal surface view, backing visual-effect layer, input dispatch, live resize, cursor, and accessibility cache.

import AppKit
import Foundation
import QuartzCore
import SwiftUI

typealias OdinViewFactory = @MainActor (CAMetalLayer, CGSize, CGFloat) -> (any OdinViewAPI)?

struct OdinSurface: NSViewRepresentable {
	let link: WindowLink
	var factory: OdinViewFactory? = nil

	func makeNSView(context: Context) -> OdinContainerView {
		let container = OdinContainerView()
		let surface = OdinSurfaceNSView(link: link, factory: factory)
		container.installSurface(surface)
		link.attachSurface(surface)
		return container
	}

	func updateNSView(_ nsView: OdinContainerView, context: Context) {}
}

@MainActor
final class OdinContainerView: NSView {
	private let backdrop = NSVisualEffectView()
	private(set) var surface: OdinSurfaceNSView?

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		backdrop.material = .underWindowBackground
		backdrop.blendingMode = .behindWindow
		backdrop.state = .followsWindowActiveState
		backdrop.autoresizingMask = [.width, .height]
		backdrop.frame = bounds
		addSubview(backdrop)
		isHidden = true
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func installSurface(_ surface: OdinSurfaceNSView) {
		self.surface = surface
		surface.autoresizingMask = [.width, .height]
		surface.frame = bounds
		addSubview(surface)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		isHidden ? nil : super.hitTest(point)
	}

	func setBackdrop(material: String, metalLayer: CAMetalLayer) {
		if material == "none" {
			backdrop.isHidden = true
			metalLayer.isOpaque = true
		} else {
			backdrop.isHidden = false
			metalLayer.isOpaque = false
		}
	}
}

@MainActor
final class OdinSurfaceNSView: NSView {
	let metalLayer = CAMetalLayer()
	private weak var link: WindowLink?
	private let factory: OdinViewFactory
	private(set) var odinView: (any OdinViewAPI)?
	private(set) var frameLoop: FrameLoop?
	private var observers: [NSObjectProtocol] = []
	private var registeredRealView: OdinView?
	private var accessibilityCache: [Any]?
	var imeCaretCSS: CGRect?
	var markedText: String?
	var markedSelection: NSRange = NSRange(location: 0, length: 0)
	private var currentCursor: OdinCursor = .default
	private var engineActive = false
	private var lastResize: (width: Float, height: Float, scale: Float)?

	init(
		link: WindowLink?,
		factory injected: OdinViewFactory? = nil
	) {
		self.link = link
		self.factory = injected ?? { layer, size, scale in OdinView(metalLayer: layer, size: size, scale: scale) }
		super.init(frame: .zero)
		wantsLayer = true
		layerContentsRedrawPolicy = .duringViewResize
		layerContentsPlacement = .topLeft
		metalLayer.contentsScale = window?.backingScaleFactor ?? 1
		let tracking = NSTrackingArea(
			rect: .zero,
			options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate],
			owner: self,
			userInfo: nil)
		addTrackingArea(tracking)
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	override func makeBackingLayer() -> CALayer { metalLayer }
	override var wantsUpdateLayer: Bool { true }
	override func updateLayer() {}
	override var acceptsFirstResponder: Bool { true }
	override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
	override var mouseDownCanMoveWindow: Bool { false }
	override var isFlipped: Bool { false }

	override func viewDidMoveToWindow() {
		super.viewDidMoveToWindow()
		if window != nil { attachToWindow() } else { detachFromWindow() }
	}

	private func attachToWindow() {
		guard odinView == nil, let window else { return }
		let scale = window.backingScaleFactor
		odinView = factory(metalLayer, bounds.size, scale)
		if let real = odinView as? OdinView {
			OdinEngine.shared.register(real, delegate: self)
			registeredRealView = real
		}
		let loop = FrameLoop { [weak self] now in
			guard let self, let view = self.odinView else { return false }
			return view.frame(now: now)
		}
		loop.attachTicker(DisplayLinkTicker(view: self, owner: loop))
		frameLoop = loop
		updateGate()
		lastResize = nil
		resizeOdin()
		observeWindow(window)
		link?.pushHostFrame(to: odinView)
	}

	private func detachFromWindow() {
		for observer in observers { NotificationCenter.default.removeObserver(observer) }
		observers.removeAll()
		frameLoop?.invalidate()
		frameLoop = nil
		if let real = registeredRealView {
			OdinEngine.shared.unregister(real)
			registeredRealView = nil
		}
		odinView = nil
		accessibilityCache = nil
		lastResize = nil
	}

	private func observeWindow(_ window: NSWindow) {
		let center = NotificationCenter.default
		observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.updateGate() }
		})
		observers.append(center.addObserver(forName: NSWindow.didMiniaturizeNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.updateGate() }
		})
		observers.append(center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.updateGate() }
		})
		observers.append(center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.odinView?.focus(true) }
		})
		observers.append(center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
			MainActor.assumeIsolated { self?.odinView?.focus(false) }
		})
	}

	func setEngineActive(_ active: Bool) {
		engineActive = active
		odinView?.setActive(active)
		updateGate()
	}

	private func updateGate() {
		guard let frameLoop else { return }
		let visible = window?.occlusionState.contains(.visible) ?? true
		frameLoop.gate = FrameGate(
			active: engineActive,
			windowVisible: visible,
			miniaturized: window?.isMiniaturized ?? false,
			size: bounds.size)
	}

	func renderInitialFrame() {
		updateGate()
		frameLoop?.renderNow()
	}

	func updateBackdrop(_ material: String) {
		(superview as? OdinContainerView)?.setBackdrop(material: material, metalLayer: metalLayer)
		link?.pushHostFrame(to: odinView)
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		resizeOdin()
	}

	override func layout() {
		super.layout()
		resizeOdin()
	}

	private func resizeOdin() {
		let scale = window?.backingScaleFactor ?? 1
		metalLayer.contentsScale = scale
		let next = (width: Float(bounds.width), height: Float(bounds.height), scale: Float(scale))
		let changed = lastResize.map { $0 != next } ?? true
		if changed {
			lastResize = next
			odinView?.resize(width: next.width, height: next.height, scale: next.scale)
			if inLiveResize { frameLoop?.renderNow() }
		}
		updateGate()
	}

	override func viewDidChangeBackingProperties() {
		super.viewDidChangeBackingProperties()
		resizeOdin()
	}

	override func viewDidChangeEffectiveAppearance() {
		super.viewDidChangeEffectiveAppearance()
		link?.pushHostFrame(to: odinView)
	}

	override func viewWillStartLiveResize() {
		super.viewWillStartLiveResize()
		metalLayer.presentsWithTransaction = true
		odinView?.setLiveResize(true)
	}

	override func viewDidEndLiveResize() {
		super.viewDidEndLiveResize()
		metalLayer.presentsWithTransaction = false
		odinView?.setLiveResize(false)
		frameLoop?.requestFrame()
	}

	func cssPoint(for event: NSEvent) -> CGPoint {
		let local = convert(event.locationInWindow, from: nil)
		return CGPoint(x: local.x, y: bounds.height - local.y)
	}

	private func send(_ event: NSEvent, phase: Int32) {
		let point = cssPoint(for: event)
		_ = odinView?.pointer(OdinInputMapping.pointer(from: event, phase: phase, cssPoint: point))
	}

	override func mouseDown(with event: NSEvent) { send(event, phase: 1) }
	override func mouseUp(with event: NSEvent) { send(event, phase: 2) }
	override func mouseDragged(with event: NSEvent) { send(event, phase: 0) }
	override func rightMouseDown(with event: NSEvent) { send(event, phase: 1) }
	override func rightMouseUp(with event: NSEvent) { send(event, phase: 2) }
	override func rightMouseDragged(with event: NSEvent) { send(event, phase: 0) }
	override func otherMouseDown(with event: NSEvent) { send(event, phase: 1) }
	override func otherMouseUp(with event: NSEvent) { send(event, phase: 2) }
	override func otherMouseDragged(with event: NSEvent) { send(event, phase: 0) }
	override func mouseMoved(with event: NSEvent) { send(event, phase: 0) }
	override func mouseExited(with event: NSEvent) { send(event, phase: 3) }
	override func scrollWheel(with event: NSEvent) { send(event, phase: 4) }

	func forwardTitlebarEvent(_ event: NSEvent) {
		switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown: send(event, phase: 1)
		case .leftMouseUp, .rightMouseUp, .otherMouseUp: send(event, phase: 2)
		case .scrollWheel: send(event, phase: 4)
		case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: send(event, phase: 0)
		default: break
		}
	}

	override func becomeFirstResponder() -> Bool {
		odinView?.focus(true)
		return super.becomeFirstResponder()
	}

	override func resignFirstResponder() -> Bool {
		odinView?.focus(false)
		return super.resignFirstResponder()
	}

	override func keyDown(with event: NSEvent) {
		if markedText == nil {
			let consumed = odinView?.key(OdinInputMapping.key(from: event, phase: 1)) ?? false
			if consumed { return }
		}
		inputContext?.handleEvent(event)
	}

	override func keyUp(with event: NSEvent) {
		odinView?.key(OdinInputMapping.key(from: event, phase: 2))
	}

	override func doCommand(by selector: Selector) {}

	private func cursorValue(_ cursor: OdinCursor) -> NSCursor {
		switch cursor {
		case .default: .arrow
		case .pointer: .pointingHand
		case .iBeam: .iBeam
		case .resizeEW: .columnResize
		case .resizeNS: .rowResize
		}
	}

	private func applyCursor(_ cursor: OdinCursor) {
		currentCursor = cursor
		guard window != nil else { return }
		cursorValue(cursor).set()
		window?.invalidateCursorRects(for: self)
	}

	override func cursorUpdate(with event: NSEvent) {
		cursorValue(currentCursor).set()
	}

	func screenRect(forCSSRect rect: CGRect) -> CGRect {
		let local = CGRect(
			x: rect.minX,
			y: bounds.height - rect.minY - rect.height,
			width: rect.width,
			height: rect.height)
		let inWindow = convert(local, to: nil)
		let origin = window?.convertPoint(toScreen: inWindow.origin) ?? inWindow.origin
		return CGRect(origin: origin, size: inWindow.size)
	}

	override func isAccessibilityElement() -> Bool { false }
	override func accessibilityRole() -> NSAccessibility.Role? { .group }

	override func accessibilityChildren() -> [Any]? {
		if accessibilityCache == nil { rebuildAccessibility() }
		return accessibilityCache
	}

	private func rebuildAccessibility() {
		guard let data = odinView?.a11ySnapshot(), !data.isEmpty else {
			accessibilityCache = []
			return
		}
		let nodes = OdinAccessibilityParser.parse(data)
		var elements: [UInt64: OdinA11yElement] = [:]
		for node in nodes {
			elements[node.id] = OdinA11yElement(node: node, surface: self, parent: self)
		}
		var roots: [Any] = []
		for node in nodes {
			guard let element = elements[node.id] else { continue }
			element.action = { [weak self] id, action in self?.odinView?.a11yAction(node: id, action: action) }
			if node.parent == 0 || node.parent == node.id || elements[node.parent] == nil {
				roots.append(element)
			} else if let parent = elements[node.parent] {
				element.parentElement = parent
				parent.accessibilityAddChildElement(element)
			}
		}
		accessibilityCache = roots
	}
}

extension OdinSurfaceNSView: OdinViewDelegate {
	func requestFrame(for view: any OdinViewAPI) {
		frameLoop?.requestFrame()
	}

	func transportSend(_ data: Data, isText: Bool, for view: any OdinViewAPI) {
		link?.odinTransportSend(data, isText: isText)
	}

	func pageSend(_ json: String, for view: any OdinViewAPI) {
		link?.handleOdinPageMessage(json)
	}

	func titlebarControls(_ rects: [CGRect], for view: any OdinViewAPI) {
		link?.updateTitlebarControls(rects)
	}

	func setCursor(_ cursor: OdinCursor, for view: any OdinViewAPI) {
		applyCursor(cursor)
	}

	func imeCaret(_ rect: CGRect, for view: any OdinViewAPI) {
		imeCaretCSS = rect
		inputContext?.invalidateCharacterCoordinates()
	}

	func a11yChanged(for view: any OdinViewAPI) {
		accessibilityCache = nil
		NSAccessibility.post(element: self, notification: .layoutChanged)
	}
}
