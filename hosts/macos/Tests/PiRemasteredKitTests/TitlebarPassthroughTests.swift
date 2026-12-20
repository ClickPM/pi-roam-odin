// Spike #2 pure routing table and event-monitor integration with synthesized events.

import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import PiRemasteredKit

@Suite struct TitlebarRouteTests {
	private func input(
		kind: TitlebarEventKind,
		hit: OdinHit,
		clickCount: Int = 1,
		captured: Bool = false,
		inBand: Bool = true,
		button: Bool = false,
		resize: Bool = false
	) -> TitlebarRouteInput {
		TitlebarRouteInput(
			kind: kind, inBand: inBand, onWindowButton: button, inResizeRegion: resize,
			hit: hit, clickCount: clickCount, captured: captured, isLeftMouse: true)
	}

	@Test func decisionTable() {
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .control)) == .forwardToOdin)
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .text)) == .forwardToOdin)
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .drag)) == .drag)
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .drag, clickCount: 2)) == .titleBarDoubleClick)
		#expect(TitlebarRoute.decide(input(kind: .scroll, hit: .control)) == .forwardToOdin)
		#expect(TitlebarRoute.decide(input(kind: .dragged, hit: .control, captured: true)) == .forwardToOdin)
		#expect(TitlebarRoute.decide(input(kind: .up, hit: .control, captured: true)) == .forwardToOdin)
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .control, button: true)) == .passThrough)
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .control, resize: true)) == .passThrough)
		#expect(TitlebarRoute.decide(input(kind: .down, hit: .none, inBand: false)) == .passThrough)
		#expect(TitlebarRoute.decide(input(kind: .dragged, hit: .none, captured: true, inBand: false)) == .forwardToOdin)
		#expect(TitlebarRoute.decide(input(kind: .up, hit: .none, captured: true, inBand: false)) == .forwardToOdin)
	}
}

extension OnScreen {
	@Suite @MainActor struct TitlebarPassthroughTests {
	private final class DragWindow: NSWindow {
		var drags = 0
		var zooms = 0
		var minimizes = 0
		override func performDrag(with event: NSEvent) { drags += 1 }
		override func performZoom(_ sender: Any?) { zooms += 1 }
		override func performMiniaturize(_ sender: Any?) { minimizes += 1 }
	}

	private func event(
		_ type: NSEvent.EventType, at location: CGPoint, in window: NSWindow, clickCount: Int = 1
	) throws -> NSEvent {
		try #require(NSEvent.mouseEvent(
			with: type, location: location, modifierFlags: [], timestamp: 1,
			windowNumber: window.windowNumber, context: nil, eventNumber: 1,
			clickCount: clickCount, pressure: 1))
	}

	private func fixture(hit: OdinHit) -> (DragWindow, OdinSurfaceNSView, FakeOdinView, TitlebarPassthrough) {
		let window = DragWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
		let fake = FakeOdinView()
		fake.hit = hit
		let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
		surface.frame = window.contentView!.bounds
		window.contentView?.addSubview(surface)
		let passthrough = TitlebarPassthrough(window: window, surface: surface)
		passthrough.updateBand(CGRect(x: 0, y: 0, width: 600, height: 52))
		return (window, surface, fake, passthrough)
	}

	private func bandWindowPoint(in window: NSWindow, x: CGFloat = 300, y: CGFloat = 20) throws -> CGPoint {
		try #require(window.odinWindowPoint(ofPage: CGPoint(x: x, y: y)))
	}

	@Test func controlDownIsForwardedConsumedAndCaptureEndsOnUp() throws {
		let (window, _, fake, passthrough) = fixture(hit: .control)
		defer { passthrough.stop() }
		let point = try bandWindowPoint(in: window)
		#expect(try passthrough.handle(event(.leftMouseDown, at: point, in: window)) == nil)
		#expect(fake.pointers.map(\.phase) == [1])
		#expect(try passthrough.handle(event(.leftMouseDragged, at: point, in: window)) == nil)
		#expect(try passthrough.handle(event(.leftMouseUp, at: point, in: window)) == nil)
		#expect(fake.pointers.map(\.phase) == [1, 0, 2])
	}

	@Test func dragRegionPerformsWindowDragAndDoubleClickZooms() throws {
		let defaults = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
		UserDefaults.standard.setVolatileDomain(defaults.merging(["AppleActionOnDoubleClick": "Maximize"]) { $1 }, forName: UserDefaults.argumentDomain)
		defer { UserDefaults.standard.setVolatileDomain(defaults, forName: UserDefaults.argumentDomain) }
		let (window, _, _, passthrough) = fixture(hit: .drag)
		defer { passthrough.stop() }
		let point = try bandWindowPoint(in: window)
		#expect(try passthrough.handle(event(.leftMouseDown, at: point, in: window)) == nil)
		#expect(window.drags == 1)
		#expect(try passthrough.handle(event(.leftMouseDown, at: point, in: window, clickCount: 2)) == nil)
		#expect(window.zooms == 1)
	}

	@Test func capturedPressLeavingBandIsForwardedAndConsumed() throws {
		let (window, _, fake, passthrough) = fixture(hit: .control)
		defer { passthrough.stop() }
		let inside = try bandWindowPoint(in: window)
		let outside = try #require(window.odinWindowPoint(ofPage: CGPoint(x: 300, y: 100)))
		#expect(try passthrough.handle(event(.leftMouseDown, at: inside, in: window)) == nil)
		#expect(try passthrough.handle(event(.leftMouseDragged, at: outside, in: window)) == nil)
		#expect(try passthrough.handle(event(.leftMouseUp, at: outside, in: window)) == nil)
		#expect(fake.pointers.map(\.phase) == [1, 0, 2])
		#expect(try passthrough.handle(event(.leftMouseDragged, at: outside, in: window)) != nil)
	}

	private final class FakeToolbarItemViewer: NSView {}

	@Test func nativeControlHierarchyClassification() {
		let viewer = FakeToolbarItemViewer()
		let inner = NSView()
		viewer.addSubview(inner)
		#expect(!TitlebarPassthrough.isNativeControl(hit: viewer), "empty toolbar item viewer itself is the flexible spacer, not a control")
		#expect(TitlebarPassthrough.isNativeControl(hit: inner))
		#expect(TitlebarPassthrough.isNativeControl(hit: NSButton()))
		#expect(!TitlebarPassthrough.isNativeControl(hit: NSView()))
	}

	@Test func scrollWheelDoesNotReadInvalidClickCount() throws {
		let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 1, wheel2: 0, wheel3: 0)
		let scroll = try #require(cg.flatMap(NSEvent.init(cgEvent:)))
		#expect(TitlebarPassthrough.clickCount(for: scroll) == 0)
	}

	@Test func movesUpdateMovabilityAndOutsideBandPassesThrough() throws {
		let (window, _, fake, passthrough) = fixture(hit: .drag)
		defer { passthrough.stop() }
		let point = try bandWindowPoint(in: window)
		#expect(try passthrough.handle(event(.mouseMoved, at: point, in: window)) != nil)
		#expect(window.isMovable)
		fake.hit = .control
		#expect(try passthrough.handle(event(.mouseMoved, at: point, in: window)) != nil)
		#expect(!window.isMovable)
		let outside = try #require(window.odinWindowPoint(ofPage: CGPoint(x: 300, y: 100)))
		#expect(try passthrough.handle(event(.leftMouseDown, at: outside, in: window)) != nil)
		#expect(window.drags == 0)
	}

	@Test func modalActiveInterceptsNativeToolbarLeftOfTitlebarBand() throws {
		let (window, _, fake, passthrough) = fixture(hit: .none)
		defer { passthrough.stop() }
		// Real macOS PiWindow reports titlebar starting past the 329pt native toolbar (`M-32`)
		passthrough.updateBand(CGRect(x: 329, y: 0, width: 271, height: 52))
		let switcherPt = try bandWindowPoint(in: window, x: 260, y: 26)
		// Inactive modal passes native toolbar click through to AppKit/SwiftUI
		#expect(try passthrough.handle(event(.leftMouseDown, at: switcherPt, in: window)) != nil)
		#expect(fake.pointers.isEmpty)
		// Active modal intercepts native toolbar click and forwards it to Odin to dismiss the modal
		passthrough.setModalActive(true)
		#expect(try passthrough.handle(event(.leftMouseDown, at: switcherPt, in: window)) == nil)
		#expect(try passthrough.handle(event(.leftMouseUp, at: switcherPt, in: window)) == nil)
		#expect(fake.pointers.map(\.phase) == [1, 2])
	}
}
}
