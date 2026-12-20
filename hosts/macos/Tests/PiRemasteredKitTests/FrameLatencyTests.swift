// Spike #8: CAMetalLayer frame cost, live-resize transaction cost, and ineligible non-blocking behavior.

import AppKit
import CoreGraphics
import Foundation
import QuartzCore
import Testing
import CPiOdin

@testable import PiRemasteredKit

extension OnScreen {
	@Suite @MainActor struct FrameLatencyTests {
		private func makeEngine() -> OpaquePointer? {
			var host = pi_odin_host()
			host.struct_size = pi_odin_sizeof_host()
			return pi_odin_engine_create(&host)
		}

		private func makeView(engine: OpaquePointer, layer: CAMetalLayer, width: Float = 1280, height: Float = 800) -> OpaquePointer? {
			var desc = pi_odin_surface_desc()
			desc.struct_size = pi_odin_sizeof_surface_desc()
			desc.kind = PI_ODIN_SURFACE_METAL_LAYER
			desc.native_handle = Unmanaged.passUnretained(layer).toOpaque()
			desc.width = width
			desc.height = height
			desc.scale = 2
			return pi_odin_view_create(engine, &desc)
		}

		private struct Measurement {
			var firstThree: [Double] = []
			var steady = FrameStats()

			var line: String {
				"first3=\(firstThree.map { String(format: "%.3fms", $0 * 1000) }.joined(separator: ",")) steady: \(steady.summary)"
			}
		}

		private func measure(view: OpaquePointer, layer: CAMetalLayer, live: Bool) -> Measurement {
			layer.presentsWithTransaction = live
			pi_odin_view_set_live_resize(view, live)
			var result = Measurement()
			for index in 0..<120 {
				let width: Float = index.isMultiple(of: 2) ? 1280 : 1279
				pi_odin_view_resize(view, width, 800, 2)
				let start = CACurrentMediaTime()
				_ = pi_odin_view_frame(view, start)
				let elapsed = CACurrentMediaTime() - start
				if index < 3 { result.firstThree.append(elapsed) } else { result.steady.record(elapsed) }
			}
			return result
		}

		private func makeLatencyWindow() -> NSWindow {
			let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
			let rect = CGRect(x: screen.minX + 20, y: screen.minY + 20, width: 1280, height: 800)
			let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
			window.level = .floating
			return window
		}

		@Test func camMetalLayerFrameLatencySpike8() async throws {
			let window = makeLatencyWindow()
			let layer = CAMetalLayer()
			layer.frame = CGRect(x: 0, y: 0, width: 1280, height: 800)
			window.contentView?.wantsLayer = true
			window.contentView?.layer?.addSublayer(layer)
			window.orderFrontRegardless()
			for _ in 0..<300 where !window.occlusionState.contains(.visible) {
				try? await Task.sleep(for: .milliseconds(10))
			}
			let onscreenPath = window.occlusionState.contains(.visible)
			if !onscreenPath { print("spike8 visibility wait exceeded 3s; measuring on the offscreen layer") }
			let engine = try #require(makeEngine())
			defer { pi_odin_engine_destroy(engine) }
			let view = try #require(makeView(engine: engine, layer: layer))
			defer { pi_odin_view_destroy(view) }
			pi_odin_view_set_active(view, true)
			let normal = measure(view: view, layer: layer, live: false)
			let live = measure(view: view, layer: layer, live: true)
			let path = onscreenPath ? "onscreen" : "offscreen"
			let line = "spike8 \(path) normal \(normal.line); live \(live.line)"
			print(line)
			fputs(line + "\n", stderr)
			#expect(normal.steady.percentile(0.95) < 0.1)
			#expect(live.steady.percentile(0.95) < 0.1)

			if onscreenPath {
				let hostView = NSView(frame: window.contentView!.bounds)
				window.contentView?.addSubview(hostView)
				var loop: FrameLoop?
				var toggle = false
				loop = FrameLoop { now in
					toggle.toggle()
					pi_odin_view_resize(view, toggle ? 1280 : 1279, 800, 2)
					_ = pi_odin_view_frame(view, now)
					return true
				}
				guard let loop else { Issue.record("missing frame loop"); return }
				loop.gate = FrameGate(active: true, windowVisible: true, miniaturized: false, size: hostView.bounds.size)
				loop.attachTicker(DisplayLinkTicker(view: hostView, owner: loop))
				loop.requestFrame()
				try await until("about sixty display-link frames") { loop.stats.count >= 60 }
				loop.invalidate()
				let paced = "spike8 paced onscreen: \(loop.stats.summary)"
				print(paced)
				fputs(paced + "\n", stderr)
				hostView.removeFromSuperview()
			}
			layer.presentsWithTransaction = false
			window.orderOut(nil)
		}

		@Test func inactiveAndZeroSizedFramesAreNonBlocking() throws {
			let layer = CAMetalLayer()
			let engine = try #require(makeEngine())
			defer { pi_odin_engine_destroy(engine) }
			let view = try #require(makeView(engine: engine, layer: layer))
			defer { pi_odin_view_destroy(view) }
			var start = CACurrentMediaTime()
			for _ in 0..<1000 { _ = pi_odin_view_frame(view, start) }
			let inactiveAverage = (CACurrentMediaTime() - start) / 1000
			pi_odin_view_resize(view, 0, 0, 2)
			pi_odin_view_set_active(view, true)
			start = CACurrentMediaTime()
			for _ in 0..<1000 { _ = pi_odin_view_frame(view, start) }
			let zeroAverage = (CACurrentMediaTime() - start) / 1000
			#expect(inactiveAverage < 0.0001)
			#expect(zeroAverage < 0.0001)
			#if PI_ODIN_SHIM
			#expect(pi_odin_shim_view_drawables(view) == 0)
			#endif
		}

		@Test func orderedOutSurfaceNeverCallsFrameAfterRequest() {
			let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
			let fake = FakeOdinView()
			let surface = OdinSurfaceNSView(link: nil) { _, _, _ in fake }
			surface.frame = window.contentView!.bounds
			window.contentView?.addSubview(surface)
			#expect(!window.occlusionState.contains(.visible))
			surface.setEngineActive(true)
			surface.renderInitialFrame()
			surface.frameLoop?.requestFrame()
			surface.frameLoop?.tick(now: CACurrentMediaTime())
			#expect(fake.frameCalls == 0)
		}
	}
}
