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

enum OdinBackdropStyle: Equatable {
	case vibrancy
	case acrylic
	case none

	init(materialName: String) {
		switch materialName.lowercased() {
		case "none":
			self = .none
		case "acrylic":
			self = .acrylic
		case "vibrancy", "mica":
			self = .vibrancy
		default:
			self = .vibrancy
		}
	}

	var visualEffectMaterial: NSVisualEffectView.Material {
		switch self {
		case .vibrancy, .none: .underWindowBackground
		case .acrylic: .hudWindow
		}
	}

	var isOpaqueMetal: Bool { self == .none }
	var hidesBackdropView: Bool { self == .none }
}

@MainActor
final class OdinContainerView: NSView {
	let backdropView = NSVisualEffectView()
	private(set) var surface: OdinSurfaceNSView?
	private(set) var currentBackdropMaterial = "vibrancy"
	private(set) var currentBackdropStyle: OdinBackdropStyle = .vibrancy

	override init(frame frameRect: NSRect) {
		super.init(frame: frameRect)
		backdropView.material = OdinBackdropStyle.vibrancy.visualEffectMaterial
		backdropView.blendingMode = .behindWindow
		backdropView.state = .followsWindowActiveState
		backdropView.autoresizingMask = [.width, .height]
		backdropView.frame = bounds
		addSubview(backdropView)
		isHidden = true
	}

	@available(*, unavailable)
	required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

	func installSurface(_ surface: OdinSurfaceNSView) {
		self.surface = surface
		surface.autoresizingMask = [.width, .height]
		surface.frame = bounds
		addSubview(surface)
		setBackdrop(material: currentBackdropMaterial, metalLayer: surface.metalLayer)
	}

	override func hitTest(_ point: NSPoint) -> NSView? {
		isHidden ? nil : super.hitTest(point)
	}

	func setBackdrop(material: String, metalLayer: CAMetalLayer) {
		let style = OdinBackdropStyle(materialName: material)
		currentBackdropMaterial = material
		currentBackdropStyle = style
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		backdropView.blendingMode = .behindWindow
		backdropView.state = .followsWindowActiveState
		if style.hidesBackdropView {
			backdropView.isHidden = true
			metalLayer.isOpaque = true
		} else {
			if backdropView.material != style.visualEffectMaterial {
				backdropView.material = style.visualEffectMaterial
			}
			backdropView.isHidden = false
			metalLayer.isOpaque = false
		}
	}

	func applyThemeAppearance(_ resolved: String?, to window: NSWindow?) {
		let target: NSAppearance? = switch resolved?.lowercased() {
		case "dark": NSAppearance(named: .darkAqua)
		case "light": NSAppearance(named: .aqua)
		default: nil
		}
		CATransaction.begin()
		CATransaction.setDisableActions(true)
		defer { CATransaction.commit() }
		if backdropView.appearance?.name != target?.name {
			backdropView.appearance = target
		}
		if let window, window.appearance?.name != target?.name {
			window.appearance = target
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
	private var accessibilityFocusedElement: OdinA11yElement?
	var imeCaretCSS: CGRect?
	var markedText: String?
	var markedSelection: NSRange = NSRange(location: 0, length: 0)
	private var imeCallbackDepth = 0
	var suppressingImeCancel = false
	private var pendingDeferredImeDiscard = false
	var discardMarkedTextHandler: (() -> Void)?
	private var currentCursor: OdinCursor = .default
	private var engineActive = false
	private var lastWindowShown: Bool?
	private var lastResize: (width: Float, height: Float, scale: Float)?
	private var lastRejectedKeyEquivalent: (timestamp: TimeInterval, keyCode: UInt16)?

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
	override var canBecomeKeyView: Bool { engineActive && !isHiddenOrHasHiddenAncestor }
	override var nextValidKeyView: NSView? { engineActive ? nil : super.nextValidKeyView }
	override var previousValidKeyView: NSView? { engineActive ? nil : super.previousValidKeyView }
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
		reassertMetalOpacity()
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
		accessibilityFocusedElement = nil
		lastWindowShown = nil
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
		let visible = window?.occlusionState.contains(.visible) ?? true
		let miniaturized = window?.isMiniaturized ?? false
		let windowShown = visible && !miniaturized
		if let prev = lastWindowShown, prev != windowShown, engineActive {
			odinView?.setActive(windowShown)
		}
		lastWindowShown = windowShown
		guard let frameLoop else { return }
		frameLoop.gate = FrameGate(
			active: engineActive,
			windowVisible: visible,
			miniaturized: miniaturized,
			size: bounds.size)
	}

	func renderInitialFrame() {
		updateGate()
		frameLoop?.renderNow()
	}

	func updateBackdrop(_ material: String) {
		(superview as? OdinContainerView)?.setBackdrop(material: material, metalLayer: metalLayer)
		link?.pushHostFrame(to: odinView)
		frameLoop?.requestFrame()
	}

	func updateThemeAppearance(_ resolved: String?) {
		(superview as? OdinContainerView)?.applyThemeAppearance(resolved, to: window)
	}

	override func setFrameSize(_ newSize: NSSize) {
		super.setFrameSize(newSize)
		resizeOdin()
	}

	override func layout() {
		super.layout()
		resizeOdin()
	}

	private func reassertMetalOpacity() {
		let wantOpaque = (superview as? OdinContainerView)?.currentBackdropStyle.isOpaqueMetal ?? false
		if metalLayer.isOpaque != wantOpaque {
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			metalLayer.isOpaque = wantOpaque
			CATransaction.commit()
		}
	}

	private func resizeOdin() {
		let scale = window?.backingScaleFactor ?? 1
		metalLayer.contentsScale = scale
		let next = (width: Float(bounds.width), height: Float(bounds.height), scale: Float(scale))
		let changed = lastResize.map { $0 != next } ?? true
		if changed {
			lastResize = next
			odinView?.resize(width: next.width, height: next.height, scale: next.scale)
			reassertMetalOpacity()
			if engineActive { frameLoop?.renderNow() }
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

	override func performKeyEquivalent(with event: NSEvent) -> Bool {
		guard event.type == .keyDown,
			engineActive,
			!isHiddenOrHasHiddenAncestor,
			markedText == nil,
			let window,
			window.firstResponder === self || window.firstResponder === window,
			OdinShortcutPolicy.shouldOfferKeyEquivalent(keyCode: event.keyCode, modifiers: event.modifierFlags)
		else {
			return super.performKeyEquivalent(with: event)
		}
		let consumed = odinView?.key(OdinInputMapping.key(from: event, phase: 1)) ?? false
		if consumed {
			lastRejectedKeyEquivalent = nil
			return true
		}
		lastRejectedKeyEquivalent = (event.timestamp, event.keyCode)
		return false
	}

	override func keyDown(with event: NSEvent) {
		if let rejected = lastRejectedKeyEquivalent,
			rejected.timestamp == event.timestamp,
			rejected.keyCode == event.keyCode
		{
			lastRejectedKeyEquivalent = nil
			return
		}
		lastRejectedKeyEquivalent = nil
		if markedText == nil {
			let consumed = odinView?.key(OdinInputMapping.key(from: event, phase: 1)) ?? false
			if consumed { return }
			if !event.modifierFlags.intersection([.command, .control]).isEmpty { return }
			if event.keyCode == OdinShortcutPolicy.keyCodeTab || event.keyCode == OdinShortcutPolicy.keyCodeEscape {
				return
			}
		}
		inputContext?.handleEvent(event)
	}

	override func keyUp(with event: NSEvent) {
		odinView?.key(OdinInputMapping.key(from: event, phase: 2))
	}

	override func insertTab(_ sender: Any?) {}
	override func insertBacktab(_ sender: Any?) {}
	override func cancelOperation(_ sender: Any?) {}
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

	func beginImeCallback() {
		imeCallbackDepth += 1
	}

	func endImeCallback() {
		imeCallbackDepth = max(0, imeCallbackDepth - 1)
	}

	func clearPendingDeferredImeDiscard() {
		pendingDeferredImeDiscard = false
	}

	func cancelImeComposition() {
		markedText = nil
		markedSelection = NSRange(location: 0, length: 0)
		if imeCallbackDepth > 0 {
			pendingDeferredImeDiscard = true
			DispatchQueue.main.async { [weak self] in
				self?.flushDeferredImeDiscard()
			}
			return
		}
		pendingDeferredImeDiscard = false
		performDiscardMarkedText()
	}

	func flushDeferredImeDiscard() {
		guard pendingDeferredImeDiscard else { return }
		pendingDeferredImeDiscard = false
		performDiscardMarkedText()
	}

	private func performDiscardMarkedText() {
		guard !suppressingImeCancel else { return }
		suppressingImeCancel = true
		defer { suppressingImeCancel = false }
		if let handler = discardMarkedTextHandler {
			handler()
		} else {
			inputContext?.discardMarkedText()
		}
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

	override var accessibilityFocusedUIElement: Any? {
		let focused: OdinA11yElement? = MainActor.assumeIsolated {
			if accessibilityCache == nil { rebuildAccessibility() }
			return accessibilityFocusedElement
		}
		return focused ?? super.accessibilityFocusedUIElement
	}

	private func rebuildAccessibility() {
		guard let data = odinView?.a11ySnapshot(), !data.isEmpty else {
			accessibilityCache = []
			accessibilityFocusedElement = nil
			return
		}
		let nodes = OdinAccessibilityParser.parse(data)
		var elements: [UInt64: OdinA11yElement] = [:]
		var focusedElement: OdinA11yElement?
		for node in nodes {
			let element = OdinA11yElement(node: node, surface: self, parent: self)
			elements[node.id] = element
			if node.focused { focusedElement = element }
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
		accessibilityFocusedElement = focusedElement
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
		imeCaretCSS = rect.height > 0.1 ? rect : nil
		inputContext?.invalidateCharacterCoordinates()
	}

	func imeCancel(for view: any OdinViewAPI) {
		cancelImeComposition()
	}

	func a11yChanged(for view: any OdinViewAPI) {
		accessibilityCache = nil
		accessibilityFocusedElement = nil
		NSAccessibility.post(element: self, notification: .layoutChanged)
	}
}
