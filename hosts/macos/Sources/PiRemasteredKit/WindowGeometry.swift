// Page-point, window-button, resize-region, and input-event mapping helpers.
// Small equivalents of PiKit's internal NSWindow+PagePoint.swift, WindowButtons.swift, and ResizeRegion.swift.

import AppKit
import Foundation

enum OdinInputMapping {
	static func modifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
		var result: UInt32 = 0
		if flags.contains(.shift) { result |= 1 << 0 }
		if flags.contains(.control) { result |= 1 << 1 }
		if flags.contains(.option) { result |= 1 << 2 }
		if flags.contains(.command) { result |= 1 << 3 }
		return result
	}

	static func button(for event: NSEvent) -> Int32 {
		button(type: event.type, buttonNumber: event.buttonNumber)
	}

	static func button(type: NSEvent.EventType, buttonNumber: Int) -> Int32 {
		switch type {
		case .leftMouseDown, .leftMouseUp, .leftMouseDragged: return 1
		case .rightMouseDown, .rightMouseUp, .rightMouseDragged: return 2
		case .otherMouseDown, .otherMouseUp, .otherMouseDragged:
			switch buttonNumber {
			case 2: return 3
			case 3: return 4
			case 4: return 5
			default: return 0
			}
		default: return 0
		}
	}

	static func pointer(from event: NSEvent, phase: Int32, cssPoint: CGPoint) -> OdinPointerEvent {
		var result = OdinPointerEvent()
		result.phase = phase
		result.button = button(for: event)
		result.x = Float(cssPoint.x)
		result.y = Float(cssPoint.y)
		switch event.type {
		case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged,
			.otherMouseDown, .otherMouseUp, .otherMouseDragged:
				result.pressure = Float(event.pressure)
			result.clickCount = UInt32(max(0, event.clickCount))
		default:
			result.pressure = 0
			result.clickCount = 0
		}
		result.modifiers = modifiers(event.modifierFlags)
		result.timestampSec = event.timestamp
		if event.type == .scrollWheel {
			result.dx = Float(-event.scrollingDeltaX)
			result.dy = Float(-event.scrollingDeltaY)
			if event.hasPreciseScrollingDeltas {
				result.pointerType = 3
			} else {
				result.dx *= 16
				result.dy *= 16
				result.pointerType = 0
			}
		}
		return result
	}

	static func key(from event: NSEvent, phase: Int32) -> OdinKeyEvent {
		// Contract gap: the ABI has no documented macOS scan-code source, so scan_code mirrors key_code.
		OdinKeyEvent(
			phase: phase,
			keyCode: UInt32(event.keyCode),
			scanCode: UInt32(event.keyCode),
			modifiers: modifiers(event.modifierFlags),
			isRepeat: event.isARepeat)
	}
}

extension NSWindow {
	func odinPagePoint(_ point: NSPoint) -> CGPoint? {
		guard let content = contentView else { return nil }
		var local = content.convert(point, from: nil)
		if !content.isFlipped { local.y = content.bounds.height - local.y }
		return local
	}

	func odinWindowPoint(ofPage point: CGPoint) -> CGPoint? {
		guard let content = contentView else { return nil }
		let local = content.isFlipped ? point : CGPoint(x: point.x, y: content.bounds.height - point.y)
		return content.convert(local, to: nil)
	}

	func odinScreenPoint(ofPage point: CGPoint) -> CGPoint? {
		odinWindowPoint(ofPage: point).map(convertPoint(toScreen:))
	}

	func odinWindowButton(at point: CGPoint) -> Bool {
		guard let screen = odinScreenPoint(ofPage: point) else { return false }
		return [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
			.compactMap { standardWindowButton($0) }
			.contains { button in
				guard let host = button.window, host === self || host.isVisible, let container = button.superview else { return false }
				let inContainer = container.convert(host.convertPoint(fromScreen: screen), from: nil)
				return button.hitTest(inContainer) != nil && button.odinDrawnOpacity > 0
			}
	}

	func odinResizeRegion(at point: CGPoint) -> Bool {
		guard styleMask.contains(.resizable), let frameView = contentView?.superview,
			let inWindow = odinWindowPoint(ofPage: point)
		else { return false }
		return frameView.hitTest(inWindow) === frameView
	}

	func odinPerformTitleBarDoubleClick() {
		switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
		case "Minimize": performMiniaturize(nil)
		case "None": break
		default: performZoom(nil)
		}
	}
}

extension NSView {
	var odinDrawnOpacity: CGFloat {
		var opacity = window?.alphaValue ?? 1
		var node: NSView? = self
		while let current = node {
			opacity *= current.layer?.presentation().map { CGFloat($0.opacity) } ?? current.alphaValue
			node = current.superview
		}
		return opacity
	}
}
