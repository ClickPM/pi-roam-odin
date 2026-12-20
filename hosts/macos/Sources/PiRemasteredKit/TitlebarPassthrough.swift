// Spike #2 titlebar event passthrough and its pure routing decision.
// EventMonitor equivalent follows PiKit's internal Window/EventMonitor.swift pattern.

import AppKit
import Foundation

enum TitlebarDecision: Equatable {
	case forwardToOdin
	case drag
	case titleBarDoubleClick
	case passThrough
}

enum TitlebarEventKind: Equatable {
	case down
	case dragged
	case up
	case move
	case scroll
}

struct TitlebarRouteInput: Equatable {
	var kind: TitlebarEventKind
	var inBand: Bool
	var onWindowButton: Bool
	var inResizeRegion: Bool
	var hit: OdinHit
	var clickCount: Int
	var captured: Bool
	var isLeftMouse: Bool
}

enum TitlebarRoute {
	static func decide(_ input: TitlebarRouteInput) -> TitlebarDecision {
		if input.captured {
			return input.kind == .dragged || input.kind == .up ? .forwardToOdin : .passThrough
		}
		guard input.inBand, !input.onWindowButton, !input.inResizeRegion else { return .passThrough }
		switch input.kind {
		case .down:
			if input.hit == .control || input.hit == .text { return .forwardToOdin }
			if input.hit == .drag, input.isLeftMouse {
				return input.clickCount == 2 ? .titleBarDoubleClick : .drag
			}
		case .scroll:
			if input.hit == .control || input.hit == .text { return .forwardToOdin }
		case .dragged, .up, .move:
			return .passThrough
		}
		return .passThrough
	}
}

@MainActor
final class PassthroughEventMonitor {
	private var monitor: Any?

	init(_ types: NSEvent.EventTypeMask, handle: @escaping @MainActor (NSEvent) -> NSEvent?) {
		monitor = NSEvent.addLocalMonitorForEvents(matching: types) { @MainActor event in handle(event) }
	}

	func stop() {
		if let monitor { NSEvent.removeMonitor(monitor) }
		monitor = nil
	}
}

@MainActor
final class TitlebarPassthrough {
	private weak var window: NSWindow?
	private weak var surface: OdinSurfaceNSView?
	private var monitor: PassthroughEventMonitor?
	private var captured = false
	private var modalActive = false
	private var titlebarBand: CGRect?

	init(window: NSWindow, surface: OdinSurfaceNSView) {
		self.window = window
		self.surface = surface
		monitor = PassthroughEventMonitor([
			.leftMouseDown, .leftMouseDragged, .leftMouseUp,
			.rightMouseDown, .rightMouseDragged, .rightMouseUp,
			.otherMouseDown, .otherMouseDragged, .otherMouseUp,
			.scrollWheel, .mouseMoved,
		]) { [weak self] event in
			guard let self else { return event }
			return self.handle(event)
		}
	}

	func updateBand(_ rect: CGRect?) {
		titlebarBand = rect
	}

	func setModalActive(_ active: Bool) {
		modalActive = active
	}

	func stop() {
		monitor?.stop()
		monitor = nil
		captured = false
		window?.isMovable = true
	}

	static func clickCount(for event: NSEvent) -> Int {
		switch event.type {
		case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
			.otherMouseDown, .otherMouseUp, .otherMouseDragged:
			event.clickCount
		default:
			0
		}
	}

	private func defaultBand(for window: NSWindow) -> CGRect? {
		guard let content = window.contentView else { return nil }
		let strip = max(0, content.bounds.height - window.contentLayoutRect.maxY)
		return CGRect(x: 0, y: 0, width: content.bounds.width, height: max(52, strip))
	}

	static func isNativeControl(hit: NSView) -> Bool {
		var node: NSView? = hit
		while let current = node {
			if current is NSControl { return true }
			if current !== hit, NSStringFromClass(type(of: current)).contains("ToolbarItem") { return true }
			node = current.superview
		}
		return false
	}

	private func nativeControlHit(at point: CGPoint, in window: NSWindow) -> Bool {
		guard let frame = window.contentView?.superview,
			let inWindow = window.odinWindowPoint(ofPage: point),
			let hit = frame.hitTest(inWindow)
		else { return false }
		return Self.isNativeControl(hit: hit)
	}

	func handle(_ event: NSEvent) -> NSEvent? {
		guard let window, let surface, event.window === window,
			!window.styleMask.contains(.fullScreen),
			let point = window.odinPagePoint(event.locationInWindow)
		else { return event }
		let band = titlebarBand ?? defaultBand(for: window)
		guard let band else { return event }
		// When a modal scrim is active, extend the intercept band across x=0..band.minX (native toolbar
		// capsules such as Back/Forward & Pi Switcher) while still exempting traffic lights below (`M-32`).
		let inBand = band.contains(point) || (modalActive && point.y >= 0 && point.y < max(52, band.maxY))
		guard inBand || captured else {
			if event.type == .mouseMoved { window.isMovable = true }
			return event
		}
		// When an Odin modal scrim (`⌘K`, Settings, Account) is open, intercept native toolbar controls
		// (including SwiftUI glass capsules like Pi switcher) BEFORE AppKit sees them and forward clicks
		// to Odin so clicking the dimmed toolbar dismisses the modal cleanly (`M-32`).
		if modalActive, !window.odinWindowButton(at: point), !window.odinResizeRegion(at: point) {
			switch event.type {
			case .leftMouseDown, .rightMouseDown, .otherMouseDown:
				surface.forwardTitlebarEvent(event)
				captured = true
				return nil
			case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
				if captured { surface.forwardTitlebarEvent(event) }
				return nil
			case .leftMouseUp, .rightMouseUp, .otherMouseUp:
				surface.forwardTitlebarEvent(event)
				captured = false
				return nil
			case .mouseMoved, .scrollWheel:
				window.isMovable = false
				surface.forwardTitlebarEvent(event)
				return nil
			default:
				return nil
			}
		}
		if !captured, nativeControlHit(at: point, in: window) { return event }
		let hit = surface.odinView?.hitTest(x: Float(point.x), y: Float(point.y)) ?? .none
		let kind: TitlebarEventKind = switch event.type {
		case .leftMouseDown, .rightMouseDown, .otherMouseDown: .down
		case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: .dragged
		case .leftMouseUp, .rightMouseUp, .otherMouseUp: .up
		case .scrollWheel: .scroll
		default: .move
		}
		if event.type == .mouseMoved {
			window.isMovable = hit == .drag
			return event
		}
		let decision = TitlebarRoute.decide(TitlebarRouteInput(
			kind: kind,
			inBand: inBand,
			onWindowButton: window.odinWindowButton(at: point),
			inResizeRegion: window.odinResizeRegion(at: point),
			hit: hit,
			clickCount: Self.clickCount(for: event),
			captured: captured,
			isLeftMouse: event.type == .leftMouseDown))
		switch decision {
		case .forwardToOdin:
			surface.forwardTitlebarEvent(event)
			if kind == .down { captured = true }
			if kind == .up { captured = false }
			return nil
		case .drag:
			window.isMovable = true
			window.performDrag(with: event)
			return nil
		case .titleBarDoubleClick:
			window.odinPerformTitleBarDoubleClick()
			return nil
		case .passThrough:
			if kind == .up { captured = false }
			return event
		}
	}
}
