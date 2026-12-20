// Shared test app trait, polling, fake views, and fake tickers.

import AppKit
import CoreGraphics
import Foundation
import Testing

@testable import PiRemasteredKit

struct AppTrait: SuiteTrait, TestScoping {
	func provideScope(
		for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
	) async throws {
		await MainActor.run { _ = NSApplication.shared }
		try await function()
	}
}

extension Trait where Self == AppTrait {
	static var app: Self { Self() }
}

// Window-opening and shared-state suites are nested here so they serialize across suites.
@Suite(.serialized, .timeLimit(.minutes(1)), .app) enum OnScreen {}

@MainActor
func until(
	_ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ done: () async throws -> Bool
) async throws {
	while try await !done() {
		do {
			try await Task.sleep(for: .milliseconds(10))
		} catch {
			Issue.record("still waiting: \(what)", sourceLocation: sourceLocation)
			throw error
		}
	}
}

// Attaches a surface to a borderless window so view creation uses the normal attachToWindow path.
@MainActor
func surfaceInWindow(_ surface: OdinSurfaceNSView, width: CGFloat = 600, height: CGFloat = 400) -> NSWindow {
	let window = NSWindow(
		contentRect: CGRect(x: 0, y: 0, width: width, height: height),
		styleMask: .borderless, backing: .buffered, defer: false)
	surface.frame = window.contentView!.bounds
	window.contentView?.addSubview(surface)
	return window
}

@MainActor
final class FakeTicker: FrameTicker {
	var isPaused = true
	var invalidated = false
	func invalidate() { invalidated = true }
}

@MainActor
final class FakeOdinView: OdinViewAPI {
	var active = false
	var liveResize = false
	var frameCalls = 0
	var framesNeeded = false
	var messages: [String] = []
	var pointers: [OdinPointerEvent] = []
	var keys: [OdinKeyEvent] = []
	var keyHandler: ((OdinKeyEvent) -> Bool)?
	var texts: [String] = []
	var committed: [String] = []
	var composed: [(String, Int32, Int32)] = []
	var focused = false
	var hit: OdinHit = .control
	var actions: [(UInt64, Int32)] = []
	var snapshot = Data()
	var size: (Float, Float, Float) = (0, 0, 0)

	func resize(width: Float, height: Float, scale: Float) { size = (width, height, scale) }
	func setActive(_ active: Bool) { self.active = active }
	func setLiveResize(_ active: Bool) { liveResize = active }
	func frame(now: Double) -> Bool { frameCalls += 1; return framesNeeded }
	func pageMessage(_ json: String) { messages.append(json) }
	func transportOpen() {}
	func transportRecv(_ data: Data, isText: Bool) {}
	func transportClosed(_ code: Int32) {}
	func pointer(_ event: OdinPointerEvent) -> Bool { pointers.append(event); return hit == .control || hit == .text }
	func key(_ event: OdinKeyEvent) -> Bool {
		keys.append(event)
		return keyHandler?(event) ?? false
	}
	func text(_ utf8: String) { texts.append(utf8) }
	func imeCompose(marked: String, selStart: Int32, selLen: Int32) { composed.append((marked, selStart, selLen)) }
	func imeCommit(_ committed: String) { self.committed.append(committed) }
	func focus(_ focused: Bool) { self.focused = focused }
	func hitTest(x: Float, y: Float) -> OdinHit { hit }
	func a11ySnapshot() -> Data { snapshot }
	func a11yAction(node: UInt64, action: Int32) { actions.append((node, action)) }
}
